import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../services/file_delivery.dart';
import 'secure_card_preview.dart';

import '../../models/app_role.dart';
import '../../models/member.dart';
import '../../repositories/institution_repository.dart';
import '../../repositories/member_repository.dart';
import '../../services/member_card_photo.dart';
import '../../services/member_identity_card.dart';
import '../../services/printed_member_card_service.dart';
import '../../repositories/district_repository.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

bool canCreateAdminMemberCard({
  required AppRole? role,
  required bool? active,
  required bool? mustChangePassword,
  required String? accountUid,
  required String? sessionUid,
}) =>
    role == AppRole.administrator &&
    active == true &&
    mustChangePassword == false &&
    accountUid != null &&
    accountUid.isNotEmpty &&
    accountUid == sessionUid;

String? _managerUid() {
  final user = PermissionService.currentUser;
  final sessionUid = SupabaseService.user?.id;
  return canCreateAdminMemberCard(
        role: user?.role,
        active: user?.isActive,
        mustChangePassword: user?.mustChangePassword,
        accountUid: user?.cloudUserId,
        sessionUid: sessionUid,
      )
      ? sessionUid
      : null;
}

bool eligibleForPrintableMemberCard(Member? member) =>
    member != null &&
    !member.isArchived &&
    member.membershipStatus == 'active' &&
    member.name.trim().isNotEmpty;

class AdminMemberCardAction extends StatelessWidget {
  const AdminMemberCardAction({super.key, required this.member});
  final Member member;

  @override
  Widget build(BuildContext context) {
    if (PermissionService.currentUser?.role != AppRole.administrator ||
        !eligibleForPrintableMemberCard(member) ||
        member.id == null) {
      return const SizedBox.shrink();
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.badge_outlined),
      label: const Text('إنشاء بطاقة المنتسب'),
      onPressed: () {
        final uid = _managerUid();
        if (uid == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تحقّق من جلسة المدير أو انتظر اكتمال تحديثها.'),
            ),
          );
          return;
        }
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                _AdminMemberCardScreen(memberId: member.id!, ownerUid: uid),
          ),
        );
      },
    );
  }
}

class _AdminMemberCardScreen extends StatefulWidget {
  const _AdminMemberCardScreen({
    required this.memberId,
    required this.ownerUid,
  });
  final int memberId;
  final String ownerUid;

  @override
  State<_AdminMemberCardScreen> createState() => _AdminMemberCardScreenState();
}

class _AdminMemberCardScreenState extends State<_AdminMemberCardScreen> {
  final _members = MemberRepository();
  final _institutions = InstitutionRepository();
  MemberIdentityCard? _card;
  Uint8List? _portrait;
  bool _busy = true;
  bool _canShow = true;
  String? _problem;
  Timer? _sessionWatch;
  StreamSubscription<dynamic>? _authWatch;
  bool get _allowed => _managerUid() == widget.ownerUid;

  @override
  void initState() {
    super.initState();
    _sessionWatch = Timer.periodic(
      const Duration(milliseconds: 700),
      (_) => _checkSession(),
    );
    _authWatch = SupabaseService.client.auth.onAuthStateChange.listen(
      (_) => _checkSession(),
    );
    unawaited(_create());
  }

  void _checkSession() {
    if (!mounted) return;
    final allowed = _allowed;
    if (allowed == _canShow) return;
    setState(() {
      _canShow = allowed;
      if (!allowed &&
          (SupabaseService.user?.id != widget.ownerUid ||
              PermissionService.currentUser != null)) {
        _portrait = null;
        _card = null;
      }
    });
  }

  Future<bool> _waitForAccess() async {
    for (var attempt = 0; attempt < 16; attempt++) {
      if (!mounted || SupabaseService.user?.id != widget.ownerUid) return false;
      if (_allowed) return true;
      if (PermissionService.currentUser != null) return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return mounted && _allowed;
  }

  Future<MemberIdentityCard> _load() async {
    final m = await _members.getById(widget.memberId);
    if (m == null || !eligibleForPrintableMemberCard(m)) {
      throw StateError('العضوية غير نشطة أو لا تتوفر بياناتها.');
    }
    final institution = await _institutions.getById(m.institutionId);
    final district = await DistrictRepository().getById(m.districtId);
    final place = institution?.name.trim() ?? '';
    return MemberIdentityCard(
      name: m.name.trim(),
      district: district?.name ?? 'غير مسجّلة',
      number: 'يُعيّن عند التصدير الأول',
      institution: place.isEmpty ? 'المؤسسة غير مسجّلة' : place,
    );
  }

  void _say(String message) {
    if (mounted && _allowed) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _create() async {
    if (mounted)
      setState(() {
        _busy = true;
        _problem = null;
      });
    try {
      if (!await _waitForAccess() || !mounted) return;
      final card = await _load();
      if (await _waitForAccess()) setState(() => _card = card);
    } catch (_) {
      if (mounted && _allowed) {
        setState(
          () => _problem = 'تعذّر إنشاء البطاقة. تحقّق من أن العضوية نشطة وأن بياناتها متوفرة.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePhoto() async {
    if (!_allowed || _busy) return;
    setState(() => _busy = true);
    try {
      final picks = await FilePicker.pickFiles(type: FileType.image);
      if (picks.isEmpty || !await _waitForAccess()) return;
      final file = picks.single;
      if (await file.length() > MemberCardPhoto.maxInputBytes) {
        throw const FormatException('Image too large');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in file.readAsByteStream()) {
        if (bytes.length + part.length > MemberCardPhoto.maxInputBytes) {
          throw const FormatException('Image too large');
        }
        bytes.add(part);
      }
      final image = await MemberCardPhoto.prepare(bytes.takeBytes());
      if (await _waitForAccess()) setState(() => _portrait = image);
    } catch (_) {
      _say('تعذّرت إضافة الصورة. اختر صورة واضحة لا تتجاوز 4 ميغابايت.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export({
    bool rotate = false,
    bool preview = false,
    bool camera = false,
  }) async {
    if (!_allowed || _busy || _card == null) return;
    setState(() => _busy = true);
    try {
      final fresh = await _load();
      if (!await _waitForAccess() || !mounted) return;
      if (preview) {
        final demo = fresh.withNumber(_card?.number ?? fresh.number);
        final data = await demo.toPdf(portrait: _portrait, preview: true);
        if (!await _waitForAccess() || !mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SecureCardPreview(
              document: data,
              canView: () => mounted && _allowed,
            ),
          ),
        );
        return;
      }
      final uuid = await _members.cloudKeyForAdminCard(widget.memberId);
      if (!await _waitForAccess() || !mounted) return;
      if (uuid == null ||
          !PrintedMemberCardService.uuid.hasMatch(uuid.toLowerCase())) {
        _say('زامن سجل المنتسب قبل إصدار رمز البطاقة.');
        return;
      }
      final issued = await const PrintedMemberCardService().issueNumbered(
        memberSyncUuid: uuid,
        camera: camera,
        rotate: rotate,
      );
      if (!await _waitForAccess() || !mounted) return;
      final numbered = fresh.withNumber(issued.serial);
      final data = await numbered.toPdf(
        portrait: _portrait,
        printedQr: issued.payload,
      );
      if (!await _waitForAccess() || !mounted) return;
      setState(() => _card = numbered);
      await deliverFile('TAM-membership-card.pdf', data);
    } catch (_) {
      _say(
        camera
            ? 'تعذّر إعداد نسخة الكاميرا. تحقّق من تفعيل الترقيم ومؤسسة العمل في البراكنة.'
            : 'تعذّر إصدار البطاقة. تحقّق من المزامنة وتفعيل ترقيم البراكنة.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cameraAccess({required bool enable}) async {
    if (!_allowed || _busy || _card == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          enable ? 'إصدار بطاقة تُقرأ بالكاميرا؟' : 'إيقاف العرض بالكاميرا؟',
        ),
        content: Text(
          enable
              ? 'أي شخص يملك الرابط أو صورة هذا الرمز يمكنه رؤية الاسم ورقم البطاقة ومكان العمل. تابع فقط إذا وافق صاحب البطاقة. لا يظهر الدليل المالي.'
              : 'لن يعرض الرمز العام المطبوع أي بيانات بعد الإيقاف. رمز التحقق الداخلي لا يتغير.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(enable ? 'تفعيل وتصدير' : 'إيقاف العرض'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_allowed || _busy) return;
    if (enable) {
      await _export(camera: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final uuid = await _members.cloudKeyForAdminCard(widget.memberId);
      if (!await _waitForAccess() || !mounted) return;
      if (uuid == null) {
        _say('زامن سجل المنتسب أولًا.');
        return;
      }
      await const PrintedMemberCardService().setPublic(
        memberSyncUuid: uuid,
        enabled: false,
      );
      _say('تم إيقاف عرض بيانات هذه البطاقة بالكاميرا.');
    } catch (_) {
      _say('تعذّر إيقاف العرض. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _sessionWatch?.cancel();
    unawaited(_authWatch?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    return Scaffold(
      appBar: AppBar(title: const Text('بطاقة المنتسب')),
      body: !_allowed || !_canShow
          ? const Center(child: Text('يتطلّب عرض البطاقة جلسة مدير نظام نشطة.'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (card == null && !_busy)
                  TextButton(
                    onPressed: _create,
                    child: Text(_problem ?? 'إعادة تحميل البطاقة'),
                  ),
                if (card != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        children: [
                          Image.asset('assets/icon.png', width: 42, height: 42),
                          const Text(
                            MemberIdentityCard.unionName,
                            textAlign: TextAlign.center,
                          ),
                          const Text(MemberIdentityCard.cardTitle),
                          const SizedBox(height: 12),
                          CircleAvatar(
                            radius: 34,
                            backgroundImage: _portrait == null
                                ? null
                                : MemoryImage(_portrait!),
                            child: _portrait == null
                                ? const Icon(Icons.person_outline)
                                : null,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            card.name,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(card.institution, textAlign: TextAlign.center),
                          Text(card.district, textAlign: TextAlign.center),
                          Text(
                            'رقم البطاقة: ${card.number}',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: _busy ? null : _choosePhoto,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: Text(
                          _portrait == null
                              ? 'إضافة صورة لهذه النسخة'
                              : 'تغيير الصورة',
                        ),
                      ),
                      if (_portrait != null)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _portrait = null),
                          child: const Text('إزالة الصورة'),
                        ),
                    ],
                  ),
                  const Text(
                    'الصورة اختيارية وتُضمَّن في هذه النسخة فقط، ولا تُرفع إلى الخادم.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy ? null : _export,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('تصدير البطاقة PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _export(preview: true),
                    icon: const Icon(Icons.preview_outlined),
                    label: const Text('معاينة وجهي البطاقة'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _cameraAccess(enable: true),
                    icon: const Icon(Icons.qr_code_2),
                    label: const Text('تصدير بطاقة تُقرأ بالكاميرا'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _cameraAccess(enable: false),
                    child: const Text('إيقاف عرض البيانات بالكاميرا'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final allow = await showDialog<bool>(
                              context: context,
                              builder: (dialog) => AlertDialog(
                                title: const Text('استبدال رمز البطاقة؟'),
                                content: const Text(
                                  'لن تعمل النسخ المطبوعة بالرمز السابق بعد الاستبدال.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, false),
                                    child: const Text('إلغاء'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(dialog, true),
                                    child: const Text('استبدال وتصدير'),
                                  ),
                                ],
                              ),
                            );
                            if (allow == true && mounted)
                              await _export(rotate: true);
                          },
                    child: const Text('استبدال رمز بطاقة مفقودة'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    MemberIdentityCard.verificationNote,
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
    );
  }
}
