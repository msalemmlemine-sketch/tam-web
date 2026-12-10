import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../repositories/user_repository.dart';
import '../../services/admin_users_service.dart';
import '../../services/cloud_config.dart';
import '../../services/permission_service.dart';
import '../../services/institution_rep_service.dart';

/// Role, access status and temporary credentials; no permanent deletion.
class AccountsManagementScreen extends StatefulWidget {
  const AccountsManagementScreen({super.key});

  @override
  State<AccountsManagementScreen> createState() =>
      _AccountsManagementScreenState();
}

class _AccountsManagementScreenState extends State<AccountsManagementScreen> {
  final _repo = UserRepository();
  final _admin = AdminUsersService();
  List<AppUser> _users = [];
  bool _busy = true;
  final _representatives = InstitutionRepService();
  Map<String, String> _repAssignments = {};
  bool _repAvailable = false;

  @override
  void initState() {
    super.initState();
    if (!PermissionService.can(Permission.manageSettings)) {
      // حماية إضافية دفاعية — الوصول الطبيعي إلى هذه الشاشة أصلًا
      // محجوب من قائمة "المزيد" لغير المدير، لكن لا ضرر من تكرار
      // التحقق هنا تحسبًا لأي طريقة وصول أخرى مستقبلية.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => Navigator.of(context).pop(),
      );
      return;
    }
    _load();
  }

  void _notify(String message) {
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _repAvailable = false;
      _repAssignments = {};
    });
    try {
      if (CloudConfig.enabled) {
        await _repo.syncProfilesFromCloud();
      } else {
        await _repo.backfillLocalMemberAccounts();
      }
      final users = await _repo.getAll();
      Map<String, String> assigned = {};
      bool ready = false;
      if (CloudConfig.enabled) {
        try {
          assigned = await _representatives.assignments();
          ready = true;
        } catch (_) {
          // Existing accounts still work before the new SQL is deployed.
        }
      }
      if (mounted)
        setState(() {
          _users = users;
          _repAssignments = assigned;
          _repAvailable = ready;
        });
    } catch (_) {
      final users = await _repo.getAll();
      if (mounted) setState(() => _users = users);
      _notify('تعذّر تحديث قائمة الحسابات من المصدر. ستظهر آخر قائمة محفوظة.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleRepresentative(
    AppUser user, {
    String? selectedScope,
  }) async {
    final account = user.cloudUserId;
    if (account == null || user.role != AppRole.member || !user.isActive) {
      _notify('يلزم حساب منتسب نشط مرتبط بالسحابة.');
      return;
    }
    final choice = selectedScope ??
        await showModalBottomSheet<String>(
          context: context,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: const Text('ممثل المؤسسة'),
                  onTap: () => Navigator.pop(ctx, 'institution'),
                ),
                ListTile(
                  title: const Text('ممثل المقاطعة'),
                  onTap: () => Navigator.pop(ctx, 'district'),
                ),
                ListTile(
                  title: const Text('إلغاء التمثيل'),
                  onTap: () => Navigator.pop(ctx, 'revoke'),
                ),
              ],
            ),
          ),
        );
    if (choice == null || !mounted) return;
    final enabled = choice != 'revoke';
    final scopeName = choice == 'district' ? 'المقاطعة' : 'المؤسسة';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? 'تعيين ممثل $scopeName؟' : 'إلغاء التمثيل؟'),
        content: Text(
          enabled
              ? 'سيتمكن ${user.displayName} من الاطلاع على أسماء المنتسبين والدفعات والديون ضمن $scopeName المرتبطة به فقط، بلا تعديل.'
              : 'سيعود الحساب إلى الاطلاع على وضعيته الشخصية فقط.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _representatives.assign(
        account,
        enabled,
        scope: enabled ? choice : "institution",
      );
      await _load();
      _notify(enabled ? 'تم تعيين ممثل $scopeName' : 'تم إلغاء التمثيل');
    } catch (_) {
      if (mounted) setState(() => _busy = false);
      _notify(
        'تعذر التعيين: تحقق من ارتباط الحساب بمنتسب نشط وصلاحية المدير والمزامنة.',
      );
    }
  }

  Future<void> _toggleActive(AppUser user) async {
    final wantActive = !user.isActive;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(wantActive ? 'تفعيل الحساب؟' : 'تعطيل الحساب؟'),
        content: Text(
          wantActive
              ? 'سيستعيد ${user.displayName} إمكانية الدخول.'
              : 'سيُمنع ${user.displayName} من الدخول، دون حذف بياناته أو دفعاته.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.setActive(user.id, wantActive);
      await _load();
    } catch (error) {
      if (mounted) setState(() => _busy = false);
      _notify(
        error is StateError
            ? error.message
            : 'تعذّر تعديل حالة الحساب. لم يؤكّد الخادم الحفظ.',
      );
    }
  }

  Future<void> _changeRole(AppUser user) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in AppRole.values)
              if (r != AppRole.member ||
                  user.memberId != null ||
                  user.role == AppRole.member)
                ListTile(
                  title: Text(r.label),
                  trailing:
                      user.role == r ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(context).pop(r.key),
                ),
            if (user.role == AppRole.member && user.isActive) ...[
              ListTile(
                title: const Text('ممثل المؤسسة'),
                onTap: () => Navigator.of(context).pop('institution'),
              ),
              ListTile(
                title: const Text('ممثل المقاطعة'),
                onTap: () => Navigator.of(context).pop('district'),
              ),
              ListTile(
                title: const Text('إلغاء التمثيل'),
                onTap: () => Navigator.of(context).pop('revoke'),
              ),
            ],
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (const {'institution', 'district', 'revoke'}.contains(choice)) {
      await _toggleRepresentative(user, selectedScope: choice);
      return;
    }
    final role = AppRoleX.fromKey(choice);
    if (role == user.role) return;
    setState(() => _busy = true);
    try {
      await _repo.updateRole(user.id, role);
      await _load();
    } catch (error) {
      if (mounted) setState(() => _busy = false);
      _notify(
        error is StateError
            ? error.message
            : 'تعذّر تغيير الدور. لم يؤكّد الخادم الحفظ.',
      );
    }
  }

  Future<void> _resetPassword(AppUser user) async {
    final controller = TextEditingController();
    final newPassword = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('كلمة مرور مؤقتة لـ ${user.displayName}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: '8 أحرف على الأقل؛ لا تستخدم رقم الهاتف',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (!mounted || newPassword == null || newPassword.length < 8) return;
    setState(() => _busy = true);
    try {
      if (CloudConfig.enabled) {
        if (user.cloudUserId == null)
          throw StateError('هذا الحساب ينتظر التجهيز السحابي.');
        final error = await _admin.resetPassword(
          user.cloudUserId!,
          newPassword,
        );
        if (error != null) throw StateError(error);
      } else {
        await _repo.issueLocalTemporaryPassword(user.id, newPassword);
      }
      await _load();
      _notify('تم ضبط كلمة مرور مؤقتة. سلّمها لصاحب الحساب عبر قناة آمنة.');
    } catch (error) {
      if (mounted) setState(() => _busy = false);
      _notify(
        error is StateError
            ? error.message
            : 'تعذّر تعيين كلمة المرور المؤقتة.',
      );
    }
  }

  Future<void> _issueMemberAccount() async {
    if (_busy ||
        !CloudConfig.enabled ||
        PermissionService.role != AppRole.administrator) return;
    setState(() => _busy = true);
    try {
      final pending = await _admin.pendingMembers();
      if (!mounted) return;
      if (pending.isEmpty) {
        _notify(
            'لا توجد حسابات جاهزة للتفعيل. راجع الأدلة المالية الناقصة أو المكررة.');
        return;
      }
      final member = await showDialog<PendingMemberAccount>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: const Text('تفعيل حساب منتسب'),
          children: [
            for (final item in pending)
              SimpleDialogOption(
                onPressed: () => Navigator.of(dialog).pop(item),
                child: ListTile(
                  title: Text(item.name),
                  subtitle: Text(item.login),
                  leading: const Icon(Icons.person_outline),
                ),
              ),
          ],
        ),
      );
      if (member == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('إصدار كلمة مؤقتة؟'),
          content: Text(
              'سيُفعّل حساب ${member.name} بصلاحية منتسب فقط. تأكد من إمكانية تسليم الكلمة لصاحبها قبل المتابعة.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.of(dialog).pop(true),
                child: const Text('تفعيل الحساب')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final issued = await _admin.issueMember(member.memberKey);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => AlertDialog(
          title: const Text('بيانات الدخول المؤقتة'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'تظهر هذه الكلمة مرة واحدة. سلّمها لصاحب الحساب على انفراد؛ سيغيّرها عند أول دخول.'),
                const SizedBox(height: 12),
                const Text('اسم الدخول:'),
                SelectableText(issued.login, textDirection: TextDirection.ltr),
                const Text('كلمة المرور المؤقتة:'),
                SelectableText(issued.temporaryPassword,
                    textDirection: TextDirection.ltr),
              ],
            ),
          ),
          actions: [
            FilledButton(
                onPressed: () => Navigator.of(dialog).pop(),
                child: const Text('إغلاق')),
          ],
        ),
      );
      if (mounted) await _load();
    } catch (_) {
      _notify(
          'لم يؤكّد الخادم التفعيل. حدّث قائمة الحسابات قبل إعادة المحاولة، وتحقق من إعدادات الخادم.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createAccount() async {
    final usernameController = TextEditingController();
    final displayNameController = TextEditingController();
    final passwordController = TextEditingController();
    AppRole selectedRole = AppRole.organizationSecretary;

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: StatefulBuilder(
          builder: (context, setSheetState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('حساب جديد', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: usernameController,
                decoration: const InputDecoration(
                  labelText: 'اسم المستخدم',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: displayNameController,
                decoration: const InputDecoration(
                  labelText: 'الاسم الظاهر',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'كلمة المرور',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<AppRole>(
                value: selectedRole,
                decoration: const InputDecoration(
                  labelText: 'الدور',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final r in AppRole.values)
                    if (r != AppRole.member)
                      DropdownMenuItem(value: r, child: Text(r.label)),
                ],
                onChanged: (r) =>
                    setSheetState(() => selectedRole = r ?? selectedRole),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('إنشاء الحساب'),
              ),
            ],
          ),
        ),
      ),
    );

    if (created != true) return;
    final username = usernameController.text.trim();
    final displayName = displayNameController.text.trim();
    final password = passwordController.text.trim();
    if (username.isEmpty || displayName.isEmpty || password.length < 8) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'يلزم اسم مستخدم واسم ظاهر وكلمة مرور من 8 أحرف على الأقل',
            ),
          ),
        );
      }
      return;
    }
    try {
      if (CloudConfig.enabled) {
        final error = await _admin.createUser(
          password: password,
          username: username,
          displayName: displayName,
          role: selectedRole.key,
        );
        if (error != null) {
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(error)));
          }
          return;
        }
      } else {
        await _repo.createLocalUser(
          username: username,
          password: password,
          displayName: displayName,
          role: selectedRole,
        );
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'تعذر إنشاء الحساب — ربما اسم المستخدم مستخدم مسبقًا. ($e)',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('إدارة الحسابات'),
        actions: [
          if (CloudConfig.enabled &&
              PermissionService.role == AppRole.administrator)
            IconButton(
              onPressed: _busy ? null : _issueMemberAccount,
              tooltip: 'تفعيل حساب منتسب',
              icon: const Icon(Icons.person_add_alt_rounded),
            ),
          IconButton(
            tooltip: 'إنشاء حساب موظف',
            onPressed: _busy ? null : _createAccount,
            icon: const Icon(Icons.person_add_alt_1_rounded),
          ),
        ],
      ),
      body: _busy
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                itemCount: _users.length +
                    (CloudConfig.enabled && !_repAvailable ? 1 : 0),
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  if (CloudConfig.enabled && !_repAvailable) {
                    if (index == 0)
                      return const Card(
                        child: ListTile(
                          title: Text('تعذر تحميل تصنيفات الممثلين'),
                          subtitle: Text(
                            'يمكن اختيار التصنيف مباشرة؛ سيؤكد الخادم الحفظ أو يعرض رسالة خطأ.',
                          ),
                        ),
                      );
                    index--;
                  }
                  final user = _users[index];
                  final isSelf = user.id == PermissionService.currentUser?.id;
                  final institution = _repAssignments[user.cloudUserId];
                  final pending =
                      CloudConfig.enabled && user.cloudUserId == null;
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: user.isActive
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context).colorScheme.errorContainer,
                        child: Icon(
                          user.isActive
                              ? Icons.person_rounded
                              : Icons.person_off_rounded,
                        ),
                      ),
                      title: Text(
                        user.displayName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${user.username} • ${institution == null ? user.role.label : institution}'
                        '${user.isActive ? '' : ' • معطّل'}'
                        '${pending ? ' • غير مرتبط سحابيًا' : ''}'
                        '${user.mustChangePassword ? ' • يحتاج تعيين كلمة مرور أو تغييرها' : ''}',
                      ),
                      trailing: isSelf || pending
                          ? null
                          : PopupMenuButton<String>(
                              onSelected: (action) {
                                switch (action) {
                                  case 'representative':
                                    _toggleRepresentative(user);
                                    break;
                                  case 'role':
                                    _changeRole(user);
                                    break;
                                  case 'toggle':
                                    _toggleActive(user);
                                    break;
                                  case 'password':
                                    _resetPassword(user);
                                    break;
                                }
                              },
                              itemBuilder: (context) => [
                                if (user.role == AppRole.member &&
                                    user.isActive)
                                  PopupMenuItem(
                                    value: 'representative',
                                    child: Text(
                                      'تصنيف ممثل المؤسسة أو المقاطعة',
                                    ),
                                  ),
                                const PopupMenuItem(
                                  value: 'role',
                                  child: Text('تعديل الدور'),
                                ),
                                PopupMenuItem(
                                  value: 'toggle',
                                  child: Text(
                                    user.isActive ? 'تعطيل' : 'تفعيل',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'password',
                                  child: Text('إعادة تعيين كلمة المرور'),
                                ),
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
