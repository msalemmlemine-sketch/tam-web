import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' show Barcode, BarcodeBar;

import '../../services/file_delivery.dart';
import 'secure_card_preview.dart';

import '../../models/app_role.dart';
import '../../repositories/member_repository.dart';
import '../../repositories/institution_repository.dart';
import '../../services/member_identity_card.dart';
import '../../services/printed_member_card_service.dart';
import '../../repositories/district_repository.dart';
import '../../services/member_card_service.dart';
import '../../services/member_card_photo.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

String? _activeUid() {
  final account = PermissionService.currentUser;
  final uid = SupabaseService.user?.id;
  return account?.isActive == true &&
          account?.mustChangePassword == false &&
          account?.cloudUserId == uid
      ? uid
      : null;
}

bool _canVerify() {
  final role = PermissionService.role;
  return _activeUid() != null &&
      (role == AppRole.administrator || role == AppRole.organizationSecretary);
}

class MyMemberCardButton extends StatelessWidget {
  const MyMemberCardButton({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = _activeUid();
    if (uid == null || PermissionService.role != AppRole.member) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: 'البطاقة النقابية الرقمية',
      icon: const Icon(Icons.badge_outlined),
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => _MemberCardScreen(uid: uid)),
      ),
    );
  }
}

class MemberCardVerifyTile extends StatelessWidget {
  const MemberCardVerifyTile({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = _activeUid();
    if (uid == null || !_canVerify()) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.qr_code_scanner),
      title: const Text('التحقق من بطاقة نقابية'),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _MemberCardScreen(uid: uid, verify: true),
        ),
      ),
    );
  }
}

class _MemberCardScreen extends StatefulWidget {
  final String uid;
  final bool verify;
  const _MemberCardScreen({required this.uid, this.verify = false});

  @override
  State<_MemberCardScreen> createState() => _MemberCardScreenState();
}

class _MemberCardScreenState extends State<_MemberCardScreen>
    with WidgetsBindingObserver {
  final _service = const MemberCardService();
  final _code = TextEditingController();
  StreamSubscription<dynamic>? _auth;
  Timer? _expiry;
  MemberCardCredential? _card;
  String? _result;
  bool _working = false;
  int _generation = 0;
  int _photoRevision = 0;
  bool _photoBusy = false;
  Uint8List? _portrait;
  MemberIdentityCard? _identity;
  bool _documentBusy = false;
  bool _restoringSession = false;
  final _portraits = const MemberCardPhoto();

  bool get _authorized =>
      _activeUid() == widget.uid &&
      (widget.verify ? _canVerify() : PermissionService.role == AppRole.member);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth = SupabaseService.client.auth.onAuthStateChange.listen((_) {
      if (!mounted) return;
      if (!_authorized) _clear();
      if (SupabaseService.user?.id == widget.uid) {
        unawaited(_recoverAfterPicker());
      }
    });
    unawaited(_loadPortrait());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_recoverAfterPicker());
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _clear();
    }
  }

  void _clear() {
    _generation++;
    _photoRevision++;
    _expiry?.cancel();
    _code.clear();
    setState(() {
      if (SupabaseService.user?.id != widget.uid) _identity = null;
      _card = null;
      _portrait = null;
      _working = false;
      _result = null;
    });
  }

  Future<bool> _waitForSession() async {
    for (var i = 0; i < 16; i++) {
      if (!mounted || SupabaseService.user?.id != widget.uid) return false;
      if (_authorized) return true;
      if (PermissionService.currentUser != null) return false;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return mounted && _authorized;
  }

  Future<void> _recoverAfterPicker() async {
    if (!mounted || _restoringSession || SupabaseService.user?.id != widget.uid)
      return;
    setState(() => _restoringSession = true);
    try {
      if (await _waitForSession()) await _loadPortrait();
    } finally {
      if (mounted) setState(() => _restoringSession = false);
    }
  }

  void _showMessage(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _createIdentityCard() async {
    if (!_authorized || widget.verify || _documentBusy) return;
    final memberId = PermissionService.currentUser?.memberId;
    if (memberId == null) {
      _showMessage('حسابك غير مرتبط بسجل عضوية. راجع إدارة النقابة.');
      return;
    }
    setState(() => _documentBusy = true);
    try {
      final member = await MemberRepository().getById(memberId);
      if (!mounted ||
          !_authorized ||
          PermissionService.currentUser?.memberId != memberId)
        return;
      if (member == null) {
        _showMessage('لم يُحمّل سجل عضويتك بعد. حدّث المزامنة ثم جرّب مجددًا.');
        return;
      }
      if (member.membershipStatus != 'active' || member.isArchived) {
        _showMessage('لا يمكن إنشاء بطاقة لعضوية غير نشطة.');
        return;
      }
      final institution = await InstitutionRepository().getById(
        member.institutionId,
      );
      final district = await DistrictRepository().getById(member.districtId);
      if (!mounted ||
          !_authorized ||
          PermissionService.currentUser?.memberId != memberId)
        return;
      setState(
        () => _identity = MemberIdentityCard(
          name: member.name.trim(),
          district: district?.name ?? 'غير مسجّلة',
          number: 'يُعيّن عند التصدير الأول',
          institution: institution?.name.trim().isNotEmpty == true
              ? institution!.name.trim()
              : 'المؤسسة غير مسجّلة',
        ),
      );
    } catch (_) {
      if (_authorized)
        _showMessage('تعذّر تحميل بيانات البطاقة. حاول مرة أخرى.');
    } finally {
      if (mounted) setState(() => _documentBusy = false);
    }
  }

  Future<void> _exportIdentityCard({bool preview = false}) async {
    final identity = _identity;
    if (!_authorized || widget.verify || _documentBusy || identity == null)
      return;
    setState(() => _documentBusy = true);
    try {
      final portrait = await _portraits.read(widget.uid);
      if (!mounted || !_authorized) return;
      if (preview) {
        final demo = await identity.toPdf(portrait: portrait, preview: true);
        if (!mounted || !_authorized || !identical(_identity, identity)) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SecureCardPreview(
              document: demo,
              canView: () => mounted && _authorized,
            ),
          ),
        );
        return;
      }
      final issued = await const PrintedMemberCardService().issueNumbered();
      if (!mounted || !_authorized || !identical(_identity, identity)) return;
      final pdf = await identity
          .withNumber(issued.serial)
          .toPdf(portrait: portrait, printedQr: issued.payload);
      if (!mounted || !_authorized || !identical(_identity, identity)) return;
      await deliverFile('TAM-membership-card.pdf', pdf);
    } catch (_) {
      if (_authorized)
        _showMessage(
          'تعذّر تجهيز رمز البطاقة للطباعة. تحقّق من الاتصال وتفعيل الخدمة.',
        );
    } finally {
      if (mounted) setState(() => _documentBusy = false);
    }
  }

  Future<void> _loadPortrait() async {
    if (kIsWeb || widget.verify || !_authorized) return;
    final revision = ++_photoRevision;
    try {
      final result = await _portraits.read(widget.uid);
      if (mounted &&
          _authorized &&
          _photoRevision == revision &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        setState(() => _portrait = result);
      }
    } catch (_) {
      // The card and QR remain usable without a picture.
    }
  }

  Future<void> _choosePortrait({bool remove = false}) async {
    if (widget.verify || !_authorized || _photoBusy) return;
    setState(() => _photoBusy = true);
    try {
      if (remove) {
        if (kIsWeb) {
          setState(() => _portrait = null);
        } else {
          await _portraits.delete(widget.uid);
        }
      } else {
        final picks = await FilePicker.pickFiles(type: FileType.image);
        if (picks.isEmpty || !await _waitForSession()) return;
        final file = picks.single;
        if (await file.length() > MemberCardPhoto.maxInputBytes) {
          throw const FormatException('Photo too large');
        }
        final data = BytesBuilder(copy: false);
        await for (final part in file.readAsByteStream()) {
          if (data.length + part.length > MemberCardPhoto.maxInputBytes) {
            throw const FormatException('Photo too large');
          }
          data.add(part);
        }
        final thumbnail = await MemberCardPhoto.prepare(data.takeBytes());
        if (!await _waitForSession()) return;
        if (kIsWeb) {
          setState(() => _portrait = thumbnail);
        } else {
          await _portraits.put(widget.uid, thumbnail);
        }
      }
      if (mounted && _authorized) await _loadPortrait();
    } catch (_) {
      if (mounted && _authorized) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذّر حفظ الصورة. جرّب صورة واضحة أصغر من 4 ميغابايت.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _submit() async {
    if (!_authorized || _working) return;
    final generation = ++_generation;
    _expiry?.cancel();
    setState(() {
      _working = true;
      _card = null;
      _result = null;
    });
    try {
      if (widget.verify) {
        final raw = _code.text.trim();
        _code.clear();
        final valid = raw.startsWith(PrintedMemberCardService.prefix)
            ? await const PrintedMemberCardService().verify(raw)
            : await _service.verify(raw);
        if (!mounted || !_authorized || generation != _generation) return;
        setState(() {
          _result = valid ? 'البطاقة سارية الآن.' : 'البطاقة غير صالحة.';
        });
      } else {
        final card = await _service.issue();
        if (!mounted || !_authorized || generation != _generation) return;
        final remaining = card.expiresAt.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          setState(
            () => _result = 'تحقّق من ضبط الوقت تلقائيًا ثم أعد المحاولة.',
          );
          return;
        }
        setState(() => _card = card);
        _expiry = Timer(
          remaining < const Duration(minutes: 5)
              ? remaining
              : const Duration(minutes: 5),
          () {
            if (!mounted || _generation != generation) return;
            setState(() {
              _card = null;
              _result = 'انتهت صلاحية الرمز. يمكنك إنشاء رمز جديد.';
            });
          },
        );
      }
    } catch (_) {
      if (!mounted || !_authorized || generation != _generation) return;
      setState(
        () => _result = widget.verify
            ? 'تعذّر التحقق. تحقّق من الاتصال وصلاحية الحساب.'
            : 'تعذّر إصدار البطاقة. تحقّق من الاتصال وحالة عضويتك.',
      );
    } finally {
      if (mounted && _authorized && generation == _generation) {
        setState(() => _working = false);
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_auth?.cancel());
    _expiry?.cancel();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final identity = _identity;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.verify ? 'التحقق من البطاقة' : 'البطاقة النقابية الرقمية',
        ),
      ),
      body: !_authorized
          ? (_restoringSession
                ? const Center(child: CircularProgressIndicator())
                : const Center(child: Text('الحساب غير مخوّل لهذه العملية.')))
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  widget.verify
                      ? 'امسح الرمز بكاميرا الهاتف، ثم ألصق النص هنا للتحقق دون عرض بيانات شخصية.'
                      : 'أنشئ بطاقة العضوية من سجلك واحفظ نسخة PDF للطباعة.',
                ),
                const SizedBox(height: 16),
                if (widget.verify)
                  TextField(
                    controller: _code,
                    maxLength: 60,
                    autocorrect: false,
                    enableSuggestions: false,
                    textDirection: TextDirection.ltr,
                    decoration: const InputDecoration(labelText: 'رمز البطاقة'),
                  ),
                if (!widget.verify)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          if (identity != null) ...[
                            Image.asset(
                              'assets/icon.png',
                              width: 38,
                              height: 38,
                            ),
                            const SizedBox(height: 5),
                            const Text(
                              MemberIdentityCard.unionName,
                              textAlign: TextAlign.center,
                            ),
                            const Text(MemberIdentityCard.cardTitle),
                            const SizedBox(height: 10),
                          ],
                          CircleAvatar(
                            radius: 34,
                            backgroundImage: _portrait == null
                                ? null
                                : MemoryImage(_portrait!),
                            child: _portrait == null
                                ? const Icon(
                                    Icons.person_outline_rounded,
                                    size: 33,
                                  )
                                : null,
                          ),
                          if (identity != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              identity.name,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            Text(
                              identity.district,
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              identity.institution,
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              'رقم البطاقة: ${identity.number}',
                              textAlign: TextAlign.center,
                            ),
                          ],
                          const SizedBox(height: 7),
                          Wrap(
                            alignment: WrapAlignment.center,
                            children: [
                              TextButton.icon(
                                onPressed: _photoBusy ? null : _choosePortrait,
                                icon: const Icon(Icons.photo_library_outlined),
                                label: Text(
                                  _portrait == null
                                      ? 'إضافة صورة شخصية'
                                      : 'تغيير الصورة',
                                ),
                              ),
                              if (_portrait != null)
                                TextButton(
                                  onPressed: _photoBusy
                                      ? null
                                      : () => _choosePortrait(remove: true),
                                  child: const Text('إزالة الصورة'),
                                ),
                            ],
                          ),
                          const Text(
                            kIsWeb
                                ? 'الصورة مؤقتة في هذه الشاشة. تُضمَّن في PDF، ولا تظهر عند التحقق من الرمز.'
                                : 'الصورة محفوظة على جهازك وتُضمَّن في PDF عند تصديره، ولا تظهر عند التحقق من الرمز.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!widget.verify) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _documentBusy ? null : _createIdentityCard,
                    icon: const Icon(Icons.badge_outlined),
                    label: Text(
                      identity == null ? 'إنشاء البطاقة' : 'تحديث البطاقة',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _documentBusy || identity == null
                        ? null
                        : _exportIdentityCard,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('تصدير البطاقة PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _documentBusy || identity == null
                        ? null
                        : () => _exportIdentityCard(preview: true),
                    icon: const Icon(Icons.preview_outlined),
                    label: const Text('معاينة وجهي البطاقة'),
                  ),
                  if (_documentBusy) const LinearProgressIndicator(),
                  const SizedBox(height: 12),
                  const Divider(),
                  const Text('التحقق من سريان العضوية'),
                  const Text('رمز حضوري مؤقت، منفصل عن نسخة البطاقة للطباعة.'),
                ],
                if (card != null)
                  Semantics(
                    image: true,
                    label: 'الرمز المؤقت للبطاقة',
                    child: Center(
                      child: SizedBox.square(
                        dimension: 240,
                        child: CustomPaint(painter: _QrPainter(card.qrPayload)),
                      ),
                    ),
                  ),
                FilledButton(
                  onPressed: _working ? null : _submit,
                  child: Text(widget.verify ? 'تحقّق الآن' : 'إنشاء رمز مؤقت'),
                ),
                if (_working) const Center(child: CircularProgressIndicator()),
                if (_result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(_result!, textAlign: TextAlign.center),
                  ),
              ],
            ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final String payload;
  const _QrPainter(this.payload);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final side = size.shortestSide - 56;
    if (side <= 0) return;
    final offset = (size.shortestSide - side) / 2;
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    final elements = Barcode.qrCode().make(payload, width: side, height: side);
    for (final entry in elements.whereType<BarcodeBar>()) {
      if (!entry.black) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          entry.left + offset,
          entry.top + offset,
          entry.width,
          entry.height,
        ),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.payload != payload;
}
