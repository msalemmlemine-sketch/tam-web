import 'package:flutter/material.dart';

import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

class UnionAuditorScreen extends StatefulWidget {
  const UnionAuditorScreen({super.key});

  @override
  State<UnionAuditorScreen> createState() => _UnionAuditorScreenState();
}

class _UnionAuditorScreenState extends State<UnionAuditorScreen> {
  final _username = TextEditingController();
  Map<String, dynamic>? _account;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final username = _username.text.trim().toLowerCase();
    if (username.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _account = null;
      _error = null;
    });
    try {
      // ILIKE is exact here: quote Postgres pattern metacharacters.
      final exact = username
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final rows = await SupabaseService.client
          .from('profiles')
          .select('id,username,display_name,is_active,is_union_auditor')
          .eq('role', 'member')
          .ilike('username', exact)
          .limit(2);
      if (!mounted) return;
      setState(() {
        if (rows.length == 1) {
          _account = rows.single;
        } else {
          _error =
              'لم يُعثر على حساب منتسب واحد مطابق. تأكّد من اسم مستخدم حساب مُفعّل.';
        }
      });
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذّر التحقق من الحساب على الخادم.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _assign() async {
    final account = _account;
    if (account == null || _busy) return;
    final enabled = account['is_union_auditor'] != true;
    final label = account['display_name'] ?? account['username'];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(enabled ? 'تعيين مراقب عام' : 'إلغاء صلاحية المراقب'),
        content: Text(enabled
            ? 'سيتمكن $label من الاطلاع على سجلات جميع المؤسسات والمقاطعات دون تعديلها.'
            : 'سيعود $label إلى صلاحيات المنتسب العادي. لن تُحذف أي بيانات.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('رجوع')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تأكيد')),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await SupabaseService.client.rpc('set_tam_union_auditor',
          params: {'target_id': account['id'], 'enabled': enabled});
      if (result != enabled) throw StateError('Unconfirmed role change');
      if (!mounted) return;
      setState(() => _account = {...account, 'is_union_auditor': enabled});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(enabled
                ? 'تم تعيين المراقب العام.'
                : 'أُلغيت صلاحية المراقب.')),
      );
    } catch (_) {
      if (mounted)
        setState(() => _error = 'تعذّر تأكيد تغيير الدور من الخادم.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (PermissionService.role != AppRole.administrator) {
      return const Scaffold(body: Center(child: Text('غير متاح لهذا الحساب.')));
    }
    final account = _account;
    return Scaffold(
      appBar: AppBar(title: const Text('تعيين مراقب عام')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'ابحث عن حساب منتسب موجود بالاسم الذي يستخدمه لتسجيل الدخول. لا تتغير كلمة مروره.'),
          const SizedBox(height: 12),
          TextField(
            controller: _username,
            enabled: !_busy,
            decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'اسم المستخدم أو الدليل المالي'),
            onChanged: (_) => setState(() {
              _account = null;
              _error = null;
            }),
            onSubmitted: (_) => _find(),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
              onPressed: _busy ? null : _find, child: const Text('بحث')),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (account != null) ...[
            ListTile(
              title: Text('${account['display_name'] ?? account['username']}'),
              subtitle: Text(
                  account['is_union_auditor'] == true ? 'مراقب عام' : 'منتسب'),
            ),
            FilledButton(
              onPressed: _busy ||
                      (account['is_active'] != true &&
                          account['is_union_auditor'] != true)
                  ? null
                  : _assign,
              child: Text(account['is_union_auditor'] == true
                  ? 'إلغاء صلاحية المراقب'
                  : 'تعيين مراقب عام'),
            ),
          ],
        ],
      ),
    );
  }
}
