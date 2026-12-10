import 'dart:convert';

import 'cloud_config.dart';
import 'cloud_admin_service.dart';
import 'supabase_service.dart';
import 'cloud_service.dart';
import 'sync_outbox.dart';

class CloudSyncSummary {
  final int pushed;
  final int pulled;
  final int failed;
  final List<String> errors;
  const CloudSyncSummary({
    required this.pushed,
    required this.pulled,
    required this.failed,
    this.errors = const [],
  });
}

class CloudSyncEngine {
  CloudSyncEngine({CloudService? cloud, SyncOutbox? outbox})
      : _cloud = cloud ?? CloudService(),
        _outbox = outbox ?? const SyncOutbox();
  final CloudService _cloud;
  final SyncOutbox _outbox;

  static Future<CloudSyncSummary>? _activeSync;

  Future<CloudSyncSummary> sync({int maxRows = 100}) async {
    final active = _activeSync;
    if (active != null) return active;
    final current = _sync(maxRows: maxRows);
    _activeSync = current;
    try {
      return await current;
    } finally {
      if (identical(_activeSync, current)) _activeSync = null;
    }
  }

  Future<CloudSyncSummary> _sync({required int maxRows}) async {
    if (!CloudConfig.enabled) {
      return const CloudSyncSummary(pushed: 0, pulled: 0, failed: 0);
    }
    var failed = 0;
    var pushed = 0;
    var pulled = 0;
    final errors = <String>[];

    if (SupabaseService.session == null) {
      return const CloudSyncSummary(
          pushed: 0,
          pulled: 0,
          failed: 0,
          errors: ['سجّل الدخول سحابيًا قبل المزامنة.']);
    }

    // Pull first so الهاتف الجديد لا يدفع بيانات seed محلية فوق السحابة.
    try {
      final skipped = await _cloud.pullAllToLocal();
      pulled = skipped == 0 ? 1 : 0;
      if (skipped > 0) errors.add('تعذّر ربط $skipped دفعة بسجلها المحلي.');
      if (skipped == 0 && await _outbox.needsFullResync()) {
        await _outbox.clearFullResyncFlag();
      }
    } catch (e) {
      errors.add('فشل السحب: $e');
    }
    if (await _outbox.needsFullResync()) {
      return CloudSyncSummary(
          pushed: 0, pulled: pulled, failed: 0, errors: errors);
    }

    final rows = await _outbox.pending(limit: maxRows);
    final blockedPayments = <int>{};
    for (final entry in rows) {
      final id = entry['id'] as int;
      final table = entry['table_name'] as String;
      final operation = entry['operation'] as String? ?? 'upsert';
      final localId = entry['local_row_id'] as int;
      if (table == 'subscription_payments' && blockedPayments.contains(localId)) {
        failed++;
        continue;
      }
      try {
        if (operation == 'delete') {
          final raw = entry['payload_json'] as String?;
          final syncUuid = raw == null
              ? null
              : (jsonDecode(raw) as Map)['sync_uuid'] as String?;
          if (syncUuid != null) {
            await _cloud.deleteRowBySyncUuid(table: table, syncUuid: syncUuid);
          }
          // لا sync_uuid محفوظ: لا شيء لحذفه سحابياً، نعتبرها منتهية.
        } else {
          final payload = Map<String, Object?>.from(
            jsonDecode(entry['payload_json'] as String? ?? '{}') as Map,
          );
          await _cloud.upsertRow(
            table: table,
            legacyId: entry['local_row_id'] as int,
            row: payload,
          );
        }
        await _outbox.markSynced(id);
        pushed++;
      } catch (e) {
        if (table == 'subscription_payments') blockedPayments.add(localId);
        await _outbox.markFailed(id, e.toString());
        failed++;
        if (errors.length < 6) errors.add('رفع $table: $e');
      }
    }

    try {
      final skipped = await _cloud.pullAllToLocal();
      pulled = skipped == 0 ? 1 : 0;
      if (skipped > 0) {
        final note = 'تعذّر ربط $skipped دفعة بسجلها المحلي.';
        if (!errors.contains(note)) errors.add(note);
      }
    } catch (e) {
      pulled = 0;
      final msg = 'فشل السحب الثاني: $e';
      if (!errors.contains(msg)) errors.add(msg);
    }
    try {
      await _provisionPendingMemberAccounts();
    } catch (e) {
      errors.add('فشل تجهيز حسابات المنتسبين: $e');
    }

    return CloudSyncSummary(
      pushed: pushed,
      pulled: pulled,
      failed: failed,
      errors: errors,
    );
  }

  Future<void> _provisionPendingMemberAccounts() async {
    if (!CloudConfig.enabled || SupabaseService.session == null) return;
    // Roles/eligible records are enforced again by the server RPC and edge function.
    final actor = await SupabaseService.client
        .from('profiles')
        .select('role,is_active')
        .eq('id', SupabaseService.session!.user.id)
        .maybeSingle();
    if (actor?['is_active'] != true ||
        !const ['organization_secretary', 'administrator', 'admin']
            .contains(actor?['role'])) return;
    final rows = await SupabaseService.client.rpc('pending_member_provisions',
        params: {'after_id': CloudAdminService.provisionCursor}) as List;
    if (rows.isEmpty) {
      CloudAdminService.provisionCursor = null;
      return;
    }
    const admin = CloudAdminService();
    var failed = 0;
    for (final row in rows) {
      final syncUuid = row['member_sync_uuid'] as String;
      CloudAdminService.provisionCursor = syncUuid;
      try {
        await admin.provisionMember(syncUuid);
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0) {
      throw StateError(
          'تعذر تجهيز $failed من حسابات المنتسبين؛ ستتم إعادة المحاولة.');
    }
  }

  Future<CloudSyncSummary> pushPending({int maxRows = 100}) =>
      sync(maxRows: maxRows);
}
