import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../models/app_role.dart';
import '../../services/permission_service.dart';
import '../../services/supabase_service.dart';

bool _matchesAccount(String uid) {
  final account = PermissionService.currentUser;
  return account?.isActive == true &&
      account?.mustChangePassword == false &&
      account?.cloudUserId == uid &&
      SupabaseService.user?.id == uid;
}

class MemberInstitutionHistoryButton extends StatelessWidget {
  final int? memberId;

  const MemberInstitutionHistoryButton({super.key, required this.memberId});

  @override
  Widget build(BuildContext context) {
    final id = memberId;
    final uid = SupabaseService.user?.id;
    final user = PermissionService.currentUser;
    if (uid == null || id == null || !_matchesAccount(uid)) {
      return const SizedBox.shrink();
    }
    final role = PermissionService.role;
    if (role != AppRole.administrator &&
        role != AppRole.organizationSecretary &&
        role != AppRole.auditor &&
        !(role == AppRole.member && user?.memberId == id)) {
      return const SizedBox.shrink();
    }
    return IconButton(
      tooltip: 'سجل التنقل بين المؤسسات',
      icon: const Icon(Icons.history),
      onPressed: () {
        if (!_matchesAccount(uid)) return;
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _InstitutionHistoryPage(memberId: id, uid: uid),
          ),
        );
      },
    );
  }
}

class _InstitutionHistoryPage extends StatefulWidget {
  final int memberId;
  final String uid;

  const _InstitutionHistoryPage({required this.memberId, required this.uid});

  @override
  State<_InstitutionHistoryPage> createState() =>
      _InstitutionHistoryPageState();
}

class _InstitutionHistoryPageState extends State<_InstitutionHistoryPage>
    with WidgetsBindingObserver {
  StreamSubscription<dynamic>? _authChanges;
  List<Map<String, dynamic>> _history = const [];
  Map<String, Map<String, dynamic>> _institutions = const {};
  String? _message;
  bool _busy = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authChanges = SupabaseService.client.auth.onAuthStateChange.listen((_) {
      if (!mounted || _matchesAccount(widget.uid)) return;
      _generation++;
      setState(() {
        _history = const [];
        _institutions = const {};
        _busy = false;
        _message = 'انتهت جلسة الحساب.';
      });
    });
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    if (!_matchesAccount(widget.uid)) return;
    setState(() {
      _busy = true;
      _message = null;
      _history = const [];
      _institutions = const {};
    });
    try {
      final local = await (await AppDatabase.instance.database).query(
        'members',
        columns: ['sync_uuid'],
        where: 'id = ?',
        whereArgs: [widget.memberId],
        limit: 1,
      );
      final syncUuid = local.isEmpty
          ? null
          : local.single['sync_uuid'] as String?;
      if (syncUuid == null || syncUuid.isEmpty) {
        throw const FormatException();
      }
      if (!mounted || generation != _generation || !_matchesAccount(widget.uid))
        return;
      final client = SupabaseService.client;
      final member = await client
          .from('members')
          .select('id')
          .eq('sync_uuid', syncUuid)
          .maybeSingle();
      if (member == null) throw const FormatException();
      if (!mounted || generation != _generation || !_matchesAccount(widget.uid))
        return;
      final rows = await client
          .from('member_institution_history')
          .select('id,institution_id,previous_institution_id,recorded_at')
          .eq('member_id', member['id'] as String)
          .order('recorded_at', ascending: false)
          .order('id', ascending: false)
          .limit(100);
      if (!mounted || generation != _generation || !_matchesAccount(widget.uid))
        return;
      final ids = rows
          .expand(
            (row) => [row['institution_id'], row['previous_institution_id']],
          )
          .whereType<String>()
          .toSet()
          .toList();
      final institutions = ids.isEmpty
          ? <Map<String, dynamic>>[]
          : await client
                .from('institutions')
                .select('id,name,latitude,longitude')
                .inFilter('id', ids);
      if (!mounted || generation != _generation || !_matchesAccount(widget.uid))
        return;
      setState(() {
        _history = rows;
        _institutions = {
          for (final row in institutions) row['id'] as String: row,
        };
        _busy = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation || !_matchesAccount(widget.uid))
        return;
      setState(() {
        _busy = false;
        _message =
            'تعذّر تحميل السجل. تحقّق من الاتصال والمزامنة ثم أعد المحاولة.';
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_matchesAccount(widget.uid)) unawaited(_reload());
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _generation++;
      setState(() {
        _history = const [];
        _institutions = const {};
        _message = null;
        _busy = true;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    unawaited(_authChanges?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allowed = _matchesAccount(widget.uid);
    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل التنقل بين المؤسسات'),
        actions: [
          if (allowed)
            IconButton(
              tooltip: 'تحديث',
              onPressed: _busy ? null : _reload,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: !allowed
          ? const Center(child: Text('انتهت جلسة الحساب.'))
          : _busy
          ? const Center(child: CircularProgressIndicator())
          : _message != null || _history.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(_message ?? 'لا توجد انتقالات مسجّلة.'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  _history.length == 100
                      ? 'آخر 100 سجل. التاريخ هو تاريخ التسجيل في الخادم.'
                      : 'التاريخ هو تاريخ التسجيل في الخادم، لا تاريخ النفاذ المهني.',
                ),
                for (final row in _history) _historyTile(row),
              ],
            ),
    );
  }

  Widget _historyTile(Map<String, dynamic> row) {
    final current = _institutions[row['institution_id']];
    final previous = _institutions[row['previous_institution_id']];
    final from = previous?['name'] as String? ?? 'مؤسسة سابقة';
    final to = current?['name'] as String? ?? 'مؤسسة غير متاحة';
    final date = DateTime.tryParse(row['recorded_at'] as String? ?? '')
        ?.toUtc();
    final timestamp =
        date?.toIso8601String().split('T').first ?? 'تاريخ غير متاح';
    final lat = current?['latitude'] as num?;
    final lon = current?['longitude'] as num?;
    return ListTile(
      title: Text(to),
      subtitle: Text(
        row['previous_institution_id'] == null
            ? 'التسجيل الأول في السجل · $timestamp'
            : 'من $from · $timestamp',
      ),
      trailing: lat != null && lon != null
          ? Tooltip(
              message: '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}',
              child: const Icon(
                Icons.place_outlined,
                semanticLabel: 'موقع المؤسسة',
              ),
            )
          : null,
    );
  }
}
