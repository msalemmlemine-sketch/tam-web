import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sqflite/sqflite.dart';

import '../core/database/app_database.dart';
import '../repositories/subscription_repository.dart';
import 'cloud_config.dart';
import 'supabase_service.dart';

class CloudService {
  CloudService({SupabaseClient? client}) : _clientOverride = client;
  final SupabaseClient? _clientOverride;
  SupabaseClient get _client => _clientOverride ?? SupabaseService.client;

  static bool get enabled => CloudConfig.enabled;
  static Future<void> initialize() => SupabaseService.initialize();

  static const _foreignKeys = {
    'institutions': {'district_id': 'districts'},
    'members': {'district_id': 'districts', 'institution_id': 'institutions'},
    'subscription_payments': {'member_id': 'members'},
  };

  Future<String?> _localSyncUuid(String table, int localId) async {
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      table,
      columns: ['sync_uuid'],
      where: 'id=?',
      whereArgs: [localId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['sync_uuid'] as String?;
  }

  Future<String?> _remoteIdBySyncUuid(String table, String syncUuid) async {
    final row = await _client
        .from(table)
        .select('id')
        .eq('sync_uuid', syncUuid)
        .maybeSingle();
    final id = row?['id'];
    return id?.toString();
  }

  Future<void> upsertRow({
    required String table,
    required int legacyId,
    required Map<String, Object?> row,
  }) async {
    if (!enabled) throw StateError('Supabase غير مهيأ.');
    final payload = Map<String, Object?>.from(row)..remove('id');
    if (table == 'members' && payload['joined_on'] == null)
      payload.remove('joined_on');
    if (payload['sync_uuid'] == null)
      payload['sync_uuid'] = await _localSyncUuid(table, legacyId);
    if (payload['sync_uuid'] == null)
      throw StateError('السجل $table#$legacyId بلا sync_uuid.');

    if (table == 'members' && payload.remove('_joined_on_only') == true) {
      final result = await _client
          .from('members')
          .update({'joined_on': payload['joined_on']})
          .eq('sync_uuid', payload['sync_uuid']!)
          .select('id,joined_on')
          .maybeSingle();
      if (result == null || result['joined_on'] != payload['joined_on']) {
        throw StateError(
          'لم يؤكد الخادم حفظ تاريخ الانتساب. تحقق من الصلاحيات.',
        );
      }
      return;
    }
    if (table == 'members') {
      payload['is_archived'] =
          payload['is_archived'] == 1 || payload['is_archived'] == true;
    }

    if (table == 'subscription_payments') {
      final rawBase = payload.remove('_payment_base');
      if (rawBase is Map) {
        payload['_payment_base'] = Map<String, Object?>.from(rawBase);
      }
      payload['direct_to_executive'] =
          payload['direct_to_executive'] == true ||
          payload['direct_to_executive'] == 1;

    }
    final fkMap = _foreignKeys[table];
    if (fkMap != null) {
      for (final entry in fkMap.entries) {
        final localValue = payload[entry.key];
        if (localValue == null) continue;
        final parentId = localValue is int
            ? localValue
            : int.tryParse('$localValue');
        if (parentId == null)
          throw StateError('معرف مرجعي غير صالح: ${entry.key}');
        final parentSync = await _localSyncUuid(entry.value, parentId);
        if (parentSync == null)
          throw StateError('السجل المرجعي ${entry.value}#$parentId غير معروف.');
        final remoteId = await _remoteIdBySyncUuid(entry.value, parentSync);
        if (remoteId == null)
          throw StateError(
            'السجل المرجعي ${entry.value} لم يصل إلى Supabase بعد.',
          );
        payload[entry.key] = remoteId;
      }
    }

    if (table == 'subscription_payments') {
      await _pushPayment(payload);
      return;
    }
    await _client.from(table).upsert(payload, onConflict: 'sync_uuid');
  }

  Future<void> _pushPayment(Map<String, Object?> payload) async {
    final rawBase = payload.remove('_payment_base');
    final uuid = payload['sync_uuid']!;
    final query = _client.from('subscription_payments');
    final remote = await query.select().eq('sync_uuid', uuid).maybeSingle();
    final cancelling = payload['voided_at'] != null;
    if (remote == null) {
      if (cancelling || rawBase != null) throw const PaymentSyncConflict();
      // Insert, not upsert: a concurrent insert may succeed first. On retry,
      // the same UUID and values are recognized instead of replayed.
      payload.remove('voided_at');
      payload.remove('void_reason');
      await query.insert(payload);
      return;
    }
    if (remote['voided_at'] != null) {
      if (cancelling && remote['void_reason'] == payload['void_reason']) return;
      throw const PaymentSyncConflict();
    }
    if (!cancelling && samePaymentBusinessState(payload, remote)) return;
    if (rawBase is! Map<String, Object?>) throw const PaymentSyncConflict();
    final base = Map<String, Object?>.of(rawBase);
    final localParentId = base['member_id'];
    if (localParentId is int) {
      final parentUuid = await _localSyncUuid('members', localParentId);
      if (parentUuid == null) throw const PaymentSyncConflict();
      base['member_id'] = await _remoteIdBySyncUuid('members', parentUuid);
      if (base['member_id'] == null) throw const PaymentSyncConflict();
    }
    if (!samePaymentBusinessState(base, remote)) throw const PaymentSyncConflict();
    final revision = remote['updated_at'];
    if (revision is! String) throw const PaymentSyncConflict();
    if (cancelling) {
      final changed = await _client.rpc('void_subscription_payment_if_current',
        params: {'payment_sync_uuid': uuid, 'reason': payload['void_reason'],
                 'expected_updated_at': revision});
      if (changed != true) throw const PaymentSyncConflict();
      return;
    }
    payload.remove('voided_at');
    payload.remove('void_reason');
    final changed = await query.update(payload).eq('sync_uuid', uuid)
        .eq('updated_at', revision).select('id').maybeSingle();
    if (changed == null) throw const PaymentSyncConflict();
  }

  Future<List<Map<String, dynamic>>> fetchAll(String table) async {
    const pageSize = 250;
    final all = <Map<String, dynamic>>[];
    String? after;
    while (true) {
      var query = _client.from(table).select('*');
      if (after != null) query = query.gt('id', after);
      final page = await query.order('id').limit(pageSize);
      if (page.isEmpty) return all;
      all.addAll(page);
      final next = page.last['id']?.toString();
      if (next == null || next == after) {
        throw StateError('تعذّر متابعة صفحات المزامنة.');
      }
      after = next;
    }
  }

  Future<void> deleteRowBySyncUuid({
    required String table,
    required String syncUuid,
  }) async {
    if (!enabled) throw StateError('Supabase غير مهيأ.');
    await _client.from(table).delete().eq('sync_uuid', syncUuid);
  }

  Future<bool> _localIsNewer(
    DatabaseExecutor db,
    String table,
    int localId,
    String? remoteUpdatedAt,
  ) async {
    if (remoteUpdatedAt == null) return false;
    final rows = await db.query(
      table,
      columns: ['updated_at'],
      where: 'id=?',
      whereArgs: [localId],
      limit: 1,
    );
    if (rows.isEmpty || rows.first['updated_at'] == null) return false;
    final local = DateTime.tryParse(rows.first['updated_at'].toString());
    final remote = DateTime.tryParse(remoteUpdatedAt);
    return local != null && remote != null && local.isAfter(remote);
  }

  /// Succeeds atomically locally. Returns the number of unresolved payments.
  Future<int> pullAllToLocal() async {
    if (!enabled) return 0;
    final database = await AppDatabase.instance.database;
    final districts = await fetchAll('districts');
    final institutions = await fetchAll('institutions');
    final members = await fetchAll('members');
    final payments = await fetchAll('subscription_payments');

    final financial = {
      'regional_expenses': await fetchAll('regional_expenses'),
      'fund_opening_overrides': await fetchAll('fund_opening_overrides'),
    };

    return database.transaction((db) async {
      final districtMap = <String, int>{};
      for (final r in districts) {
        final sync = r['sync_uuid']?.toString();
        if (sync == null) continue;
        final bySync = await db.query(
          'districts',
          where: 'sync_uuid=?',
          whereArgs: [sync],
          limit: 1,
        );
        int? id = bySync.isEmpty ? null : bySync.first['id'] as int;
        if (id != null &&
            await _localIsNewer(
              db,
              'districts',
              id,
              r['updated_at']?.toString(),
            )) {
          districtMap[r['id'].toString()] = id;
          continue;
        }
        final name = r['name'];
        if (id == null && name != null) {
          // لا يوجد صف محلي بنفس sync_uuid، لكن قد يوجد صف بنفس الاسم
          // من البذر الأولي (_seedBraeknaInstitutions) الذي يُنشئ نفس
          // أسماء المناطق محليًا عند أول تشغيل بمعرف مختلف عن السحابة.
          // بدون هذا الفحص، الإدخال أدناه يصطدم بقيد UNIQUE على name.
          final byName = await db.query(
            'districts',
            where: 'name=?',
            whereArgs: [name],
            limit: 1,
          );
          if (byName.isNotEmpty) id = byName.first['id'] as int;
        }
        final values = {
          'sync_uuid': sync,
          'name': r['name'],
          'sort_order': r['sort_order'] ?? 0,
          'created_at': r['created_at'] ?? DateTime.now().toIso8601String(),
          'updated_at':
              r['updated_at'] ??
              r['created_at'] ??
              DateTime.now().toIso8601String(),
        };
        if (id == null)
          id = await db.insert('districts', values);
        else
          await db.update('districts', values, where: 'id=?', whereArgs: [id]);
        districtMap[r['id'].toString()] = id;
      }

      final institutionMap = <String, int>{};
      for (final r in institutions) {
        final sync = r['sync_uuid']?.toString();
        final districtId = districtMap[r['district_id']?.toString()];
        if (sync == null || districtId == null) continue;
        final bySync = await db.query(
          'institutions',
          where: 'sync_uuid=?',
          whereArgs: [sync],
          limit: 1,
        );
        int? id = bySync.isEmpty ? null : bySync.first['id'] as int;
        if (id != null &&
            await _localIsNewer(
              db,
              'institutions',
              id,
              r['updated_at']?.toString(),
            )) {
          institutionMap[r['id'].toString()] = id;
          continue;
        }
        final name = r['name'];
        if (id == null && name != null) {
          // نفس منطق districts أعلاه، لكن القيد هنا مركّب
          // (district_id, name) بدل عمود مفرد.
          final byName = await db.query(
            'institutions',
            where: 'district_id=? AND name=?',
            whereArgs: [districtId, name],
            limit: 1,
          );
          if (byName.isNotEmpty) id = byName.first['id'] as int;
        }
        final values = {
          'sync_uuid': sync,
          'district_id': districtId,
          'name': r['name'],
          'total_staff': r['total_staff'] ?? 0,
          'sipes_members': r['sipes_members'] ?? 0,
          'snes_members': r['snes_members'] ?? 0,
          'other_union_members': r['other_union_members'] ?? 0,
          'non_union_staff': r['non_union_staff'] ?? 0,
          'created_at': r['created_at'] ?? DateTime.now().toIso8601String(),
          'updated_at':
              r['updated_at'] ??
              r['created_at'] ??
              DateTime.now().toIso8601String(),
        };
        if (id == null)
          id = await db.insert('institutions', values);
        else
          await db.update(
            'institutions',
            values,
            where: 'id=?',
            whereArgs: [id],
          );
        institutionMap[r['id'].toString()] = id;
      }

      final pendingMembers = (await db.query(
        'sync_outbox',
        columns: ['local_row_id'],
        where: 'table_name=? AND synced_at IS NULL',
        whereArgs: ['members'],
      )).map((row) => row['local_row_id'] as int).toSet();
      final memberMap = <String, int>{};
      for (final r in members) {
        final sync = r['sync_uuid']?.toString();
        final districtId = districtMap[r['district_id']?.toString()];
        final institutionId = institutionMap[r['institution_id']?.toString()];
        if (sync == null || districtId == null || institutionId == null)
          continue;
        final bySync = await db.query(
          'members',
          where: 'sync_uuid=?',
          whereArgs: [sync],
          limit: 1,
        );
        int? id = bySync.isEmpty ? null : bySync.first['id'] as int;
        if (id != null &&
            (pendingMembers.contains(id) ||
                await _localIsNewer(
                  db,
                  'members',
                  id,
                  r['updated_at']?.toString(),
                ))) {
          memberMap[r['id'].toString()] = id;
          continue;
        }
        final values = {
          'sync_uuid': sync,
          'district_id': districtId,
          'institution_id': institutionId,
          'name': r['name'],
          'guide': r['guide'],
          'card_no': r['card_no'],
          'phone': r['phone'],
          'notes': r['notes'],
          'membership_status': r['membership_status'] ?? 'active',
          'status_date': r['status_date'],
          if (r.containsKey('joined_on')) 'joined_on': r['joined_on'],
          'is_archived': r['is_archived'] == true ? 1 : 0,
          'created_at': r['created_at'] ?? DateTime.now().toIso8601String(),
          'updated_at':
              r['updated_at'] ??
              r['created_at'] ??
              DateTime.now().toIso8601String(),
        };
        if (id == null)
          id = await db.insert('members', values);
        else
          await db.update('members', values, where: 'id=?', whereArgs: [id]);
        memberMap[r['id'].toString()] = id;
      }

      final skipped = await applyPaymentRows(db, payments, memberMap);

      for (final table in ['regional_expenses', 'fund_opening_overrides']) {
        final rows = financial[table]!;
        for (final r in rows) {
          final sync = r['sync_uuid']?.toString();
          if (sync == null) continue;
          final bySync = await db.query(
            table,
            where: 'sync_uuid=?',
            whereArgs: [sync],
            limit: 1,
          );
          int? id = bySync.isEmpty ? null : bySync.first['id'] as int;
          if (id != null &&
              await _localIsNewer(db, table, id, r['updated_at']?.toString()))
            continue;
          final values = table == 'regional_expenses'
              ? {
                  'sync_uuid': sync,
                  'amount': (r['amount'] as num?)?.toDouble() ?? 0,
                  'expense_date': r['expense_date'],
                  'category': r['category'] ?? 'أخرى',
                  'description': r['description'],
                  'created_at':
                      r['created_at'] ?? DateTime.now().toIso8601String(),
                  'updated_at':
                      r['updated_at'] ??
                      r['created_at'] ??
                      DateTime.now().toIso8601String(),
                }
              : {
                  'sync_uuid': sync,
                  'year': r['year'],
                  'amount': (r['amount'] as num?)?.toDouble() ?? 0,
                  'notes': r['notes'],
                  'created_at':
                      r['created_at'] ?? DateTime.now().toIso8601String(),
                  'updated_at':
                      r['updated_at'] ??
                      r['created_at'] ??
                      DateTime.now().toIso8601String(),
                };
          if (id == null)
            await db.insert(table, values);
          else
            await db.update(table, values, where: 'id=?', whereArgs: [id]);
        }
      }
      return skipped;
    });
  }

  /// Reconciles the visible rows by stable ID. A pending local write wins the
  /// pre-push pull; the result will be checked again after upload.
  Future<int> applyPaymentRows(
    DatabaseExecutor db,
    List<Map<String, dynamic>> payments,
    Map<String, int> memberMap,
  ) async {
    final pendingRows = await db.query(
      'sync_outbox',
      columns: ['local_row_id'],
      where: 'table_name=? AND synced_at IS NULL',
      whereArgs: ['subscription_payments'],
    );
    final pending = pendingRows.map((r) => r['local_row_id'] as int).toSet();
    final groups = <(int, int)>{};
    var skipped = 0;
    for (final r in payments) {
      final sync = r['sync_uuid']?.toString();
      final remoteMember = r['member_id']?.toString();
      final memberId = memberMap[remoteMember];
      final year = (r['payment_year'] as num?)?.toInt();
      if (sync == null ||
          sync.isEmpty ||
          year == null ||
          (remoteMember != null && memberId == null)) {
        skipped++;
        continue;
      }
      final bySync = await db.query(
        'subscription_payments',
        where: 'sync_uuid=?',
        whereArgs: [sync],
        limit: 1,
      );
      final old = bySync.firstOrNull;
      final id = old?['id'] as int?;
      if (old?['member_id'] case final int member) {
        groups.add((member, old!['payment_year'] as int));
      }
      if (id != null && pending.contains(id)) continue;
      // A cancelled payment is an immutable tombstone. A delayed or old
      // server response must never restore it to active balances.
      if (old?['voided_at'] != null && r['voided_at'] == null) continue;
      if (memberId != null) groups.add((memberId, year));
      if (id != null &&
          await _localIsNewer(
            db,
            'subscription_payments',
            id,
            r['updated_at']?.toString(),
          ))
        continue;
      final values = {
        'sync_uuid': sync,
        'member_id': memberId,
        'member_name': r['member_name'],
        'financial_guide': r['financial_guide'],
        'card_no': r['card_no'],
        'payment_year': year,
        'payment_month': r['payment_month'],
        'payment_date': r['payment_date'],
        'subscription_amount':
            (r['subscription_amount'] as num?)?.toDouble() ?? 0,
        'card_fee': (r['card_fee'] as num?)?.toDouble() ?? 0,
        'total_amount': (r['total_amount'] as num?)?.toDouble() ?? 0,
        'source': r['source'],
        'source_name': r['source_name'],
        'payment_method': r['payment_method'] ?? 'cash',
        'payment_reference': r['payment_reference'],
        'matched_by': r['matched_by'],
        'direct_to_executive': r['direct_to_executive'] == true ? 1 : 0,
        'import_batch_id': r['import_batch_id'],
        'row_hash': r['row_hash'],
        'notes': r['notes'],
        'voided_at': r['voided_at'],
        'void_reason': r['void_reason'],
        'created_at': r['created_at'] ?? DateTime.now().toIso8601String(),
        'updated_at':
            r['updated_at'] ??
            r['created_at'] ??
            DateTime.now().toIso8601String(),
      };
      if (id == null) {
        await db.insert('subscription_payments', values);
      } else {
        if (old?['member_id'] != memberId || old?['payment_year'] != year) {
          await db.delete(
            'payment_allocations',
            where: 'payment_id=?',
            whereArgs: [id],
          );
        }
        await db.update(
          'subscription_payments',
          values,
          where: 'id=?',
          whereArgs: [id],
        );
      }
    }

    final subscription = SubscriptionRepository();
    for (final (memberId, year) in groups) {
      await subscription.rebuildAllocations(db, memberId, year);
    }
    return skipped;
  }
}


class PaymentSyncConflict implements Exception {
  const PaymentSyncConflict();
  @override
  String toString() =>
      'تعارض دفعة: النسخة السحابية مختلفة أو لم يعد السجل متاحًا. '
      'حُفظت العملية محليًا ولم يُستبدل السجل السحابي. راجع مسؤول المالية.';
}

bool samePaymentBusinessState(Map<String, Object?> a, Map<String, Object?> b) {
  const keys = ['member_id', 'member_name', 'financial_guide', 'card_no',
    'payment_year', 'payment_month', 'payment_date', 'subscription_amount',
    'card_fee', 'total_amount', 'payment_method', 'payment_reference',
    'direct_to_executive', 'notes'];
  Object? normalize(String key, Object? value) {
    if (key == 'direct_to_executive') return value == true || value == 1;
    if (key == 'payment_method') return value ?? 'cash';
    return value;
  }
  return keys.every((key) => normalize(key, a[key]) == normalize(key, b[key]));
}
