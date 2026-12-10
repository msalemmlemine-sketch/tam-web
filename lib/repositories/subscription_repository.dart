import 'package:sqflite/sqflite.dart';

import '../core/database/app_database.dart';
import '../models/subscription_payment.dart';
import '../models/app_role.dart';
import '../services/permission_service.dart';
import '../services/subscription_calculator.dart';
import '../services/sync_outbox.dart';

class SubscriptionRepository {
  Future<Database> get _db => AppDatabase.instance.database;

  Future<Map<String, double>> getSettings() async {
    final db = await _db;
    final rows = await db.query('subscription_settings');
    final map = <String, double>{};
    for (final row in rows) {
      map[row['setting_key'] as String] =
          double.tryParse(row['setting_value'] as String? ?? '0') ?? 0;
    }
    return map;
  }

  Future<void> updateSetting(String key, double value) async {
    final db = await _db;
    await db.update(
        'subscription_settings', {'setting_value': value.toString()},
        where: 'setting_key = ?', whereArgs: [key]);
  }

  Future<void> _ensureDues(DatabaseExecutor db, int memberId, int year,
      double fallbackAmount) async {
    final now = DateTime.now().toIso8601String();
    for (var month = 1; month <= 12; month++) {
      final rate = await db.query('subscription_rates',
          where: 'due_year = ? AND due_month = ?',
          whereArgs: [year, month],
          limit: 1);
      final amount = rate.isEmpty
          ? fallbackAmount
          : (rate.first['amount'] as num).toDouble();
      await db.insert(
          'subscription_dues',
          {
            'member_id': memberId,
            'due_year': year,
            'due_month': month,
            'amount': amount,
            'created_at': now
          },
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  /// Rebuilds only the changed member/year, including rows received from
  /// another device. The caller owns the transaction.
  Future<void> rebuildAllocations(
      DatabaseExecutor db, int memberId, int year) async {
    await db.rawDelete('''
      DELETE FROM payment_allocations
      WHERE payment_id IN (
        SELECT id FROM subscription_payments WHERE member_id=? AND payment_year=?
      )
    ''', [memberId, year]);
    final rows = await db.query('subscription_payments',
        columns: ['id', 'subscription_amount'],
        where: 'member_id=? AND payment_year=? AND voided_at IS NULL',
        whereArgs: [memberId, year],
        orderBy:
            "COALESCE(payment_date, created_at), created_at, COALESCE(sync_uuid, ''), id");
    if (rows.isEmpty) return;
    final setting = await db.query('subscription_settings',
        where: 'setting_key=?', whereArgs: ['monthly_amount'], limit: 1);
    final fallback = setting.isEmpty
        ? 100.0
        : double.tryParse(setting.first['setting_value'] as String? ?? '') ??
            100.0;
    await _ensureDues(db, memberId, year, fallback);
    final dues = await db.query('subscription_dues',
        columns: ['id', 'amount'],
        where: 'member_id=? AND due_year=?',
        whereArgs: [memberId, year],
        orderBy: 'due_month');
    final paid = <Object, int>{};
    const calculator = SubscriptionCalculator();
    final now = DateTime.now().toUtc().toIso8601String();
    for (final row in rows) {
      final amount =
          MoneyUtils.toMinorUnits((row['subscription_amount'] as num?) ?? 0);
      if (amount <= 0) continue;
      final results = calculator.allocatePayment(
        paymentAmount: amount,
        outstandingDuesOldestFirst: dues
            .map((d) => DueLineItem(
                  id: d['id'] as int,
                  amountDue: MoneyUtils.toMinorUnits(d['amount'] as num),
                  amountAlreadyPaid: paid[d['id']] ?? 0,
                ))
            .toList(),
      );
      for (final allocation in results.allocations) {
        final dueId = allocation.dueId;
        paid[dueId] = (paid[dueId] ?? 0) + allocation.allocatedAmount;
        await db.insert('payment_allocations', {
          'payment_id': row['id'],
          'due_id': dueId,
          'allocated_amount': allocation.allocatedAmount,
          'created_at': now,
        });
      }
    }
  }

  Future<void> _queuePayment(DatabaseExecutor db, int id,
      {Map<String, Object?>? previous}) async {
    final row = (await db.query('subscription_payments',
            where: 'id=?', whereArgs: [id], limit: 1))
        .single;
    await const SyncOutbox().enqueueUpsert(
        db: db, table: 'subscription_payments', localRowId: id, row: { ...row, if (previous != null) '_payment_base': previous });
  }

  Future<int> recordPayment(SubscriptionPayment payment) async {
    PermissionService.require(Permission.addPayments);
    final db = await _db;
    return db.transaction((txn) async {
      final id = await txn.insert('subscription_payments', payment.toMap());
      await _queuePayment(txn, id);
      if (payment.memberId case final memberId?) {
        await rebuildAllocations(txn, memberId, payment.paymentYear);
      }
      await _audit(txn, 'create', 'subscription_payment', id,
          'إضافة دفعة: ${payment.paymentMethod} / ${payment.totalAmount}');
      return id;
    });
  }

  Future<int> updatePayment(SubscriptionPayment payment) async {
    PermissionService.require(Permission.editPayments);
    if (payment.id == null) throw ArgumentError('payment.id is required');
    final db = await _db;
    return db.transaction((txn) async {
      final id = payment.id!;
      final existing = await txn.query('subscription_payments',
          where: 'id=? AND voided_at IS NULL', whereArgs: [id], limit: 1);
      if (existing.isEmpty) throw StateError('الدفعة غير متاحة للتعديل.');
      final old = existing.single;
      final receiptUuid = old['sync_uuid'] ?? 'LOCAL-$id';
      final receipt = await txn.query('payment_receipt_snapshots',
        where: 'payment_key=? AND confirmed=1', whereArgs: [receiptUuid],
        limit: 1);
      if (receipt.isNotEmpty) {
        throw StateError('ألغِ الدفعة الصادر وصلها ثم سجّل التصحيح.');
      }
      final values = payment.toMap()
        ..remove('id')
        ..remove('created_at')
        ..remove('source')
        ..remove('source_name')
        ..remove('import_batch_id')
        ..remove('row_hash')
        ..remove('matched_by');
      values['updated_at'] = DateTime.now().toUtc().toIso8601String();
      final count = await txn.update('subscription_payments', values,
          where: 'id=?', whereArgs: [id]);
      await txn.delete('payment_allocations',
          where: 'payment_id=?', whereArgs: [id]);
      final groups = <(int, int)>{
        if (old['member_id'] case final int m) (m, old['payment_year'] as int),
        if (payment.memberId case final m?) (m, payment.paymentYear),
      };
      for (final (memberId, year) in groups) {
        await rebuildAllocations(txn, memberId, year);
      }
      await _audit(txn, 'update', 'subscription_payment', id,
          'تصحيح دفعة: ${old['total_amount']} ← ${payment.totalAmount}');
      await _queuePayment(txn, id, previous: old);
      return count;
    });
  }

  /// A cancellation is an audited tombstone, not a physical deletion.
  Future<int> voidPayment(int id, {required String reason}) async {
    PermissionService.require(Permission.deletePayments);
    final note = reason.trim();
    if (note.isEmpty || note.length > 250)
      throw ArgumentError('أدخل سبب الإلغاء.');
    final db = await _db;
    return db.transaction((txn) async {
      final rows = await txn.query('subscription_payments',
          where: 'id=? AND voided_at IS NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      final old = rows.single;
      final now = DateTime.now().toUtc().toIso8601String();
      final count = await txn.update('subscription_payments',
          {'voided_at': now, 'void_reason': note, 'updated_at': now},
          where: 'id=?', whereArgs: [id]);
      await txn.delete('payment_allocations',
          where: 'payment_id=?', whereArgs: [id]);
      if (old['member_id'] case final int memberId) {
        await rebuildAllocations(txn, memberId, old['payment_year'] as int);
      }
      await _audit(txn, 'void', 'subscription_payment', id, note);
      await _queuePayment(txn, id, previous: old);
      return count;
    });
  }

  Future<List<SubscriptionPayment>> paymentsForMember(int memberId) async {
    final db = await _db;
    final rows = await db.query('subscription_payments',
        where: 'member_id = ? AND voided_at IS NULL',
        whereArgs: [memberId],
        orderBy: 'payment_year DESC, payment_month DESC, id DESC');
    return rows.map(SubscriptionPayment.fromMap).toList();
  }

  Future<List<SubscriptionPayment>> paymentsForYear(int year) async {
    final db = await _db;
    final rows = await db.query('subscription_payments',
        where: 'payment_year = ? AND voided_at IS NULL',
        whereArgs: [year],
        orderBy: 'payment_month ASC, id ASC');
    return rows.map(SubscriptionPayment.fromMap).toList();
  }

  Future<List<SubscriptionPayment>> recentPayments({int limit = 5}) =>
      searchPayments(query: '', limit: limit);

  /// The staff-facing search stays on device and never shows voided payments.
  Future<List<SubscriptionPayment>> searchPayments({
    required String query,
    int? year,
    int limit = 100,
  }) async {
    PermissionService.require(Permission.viewReports);
    final db = await _db;
    final filters = <String>['p.voided_at IS NULL'];
    final args = <Object?>[];
    if (year != null) {
      filters.add('p.payment_year = ?');
      args.add(year);
    }
    final text = query.trim();
    if (text.isNotEmpty) {
      // Escape literal LIKE wildcards; use one bound parameter per field.
      final escaped = text
          .replaceAll('!', '!!')
          .replaceAll('%', '!%')
          .replaceAll('_', '!_');
      final fields = [
        'p.member_name',
        'm.name',
        'p.financial_guide',
        'm.guide',
        'p.card_no',
        'm.card_no',
        'p.payment_reference'
      ];
      filters.add('(' +
          fields
              .map((field) => "COALESCE($field, '') LIKE ? ESCAPE '!'")
              .join(' OR ') +
          ')');
      args.addAll(List.filled(fields.length, '%$escaped%'));
    }
    args.add(limit.clamp(1, 200).toInt());
    final rows = await db.rawQuery('''
      SELECT p.* FROM subscription_payments p
      LEFT JOIN members m ON m.id = p.member_id
      WHERE ${filters.join(' AND ')}
      ORDER BY COALESCE(NULLIF(p.payment_date,''),substr(p.created_at,1,10)) DESC, p.id DESC
      LIMIT ?
    ''', args);
    return rows.map(SubscriptionPayment.fromMap).toList(growable: false);
  }

  Future<double> totalSubscriptionPaidByMember(int memberId,
      {int? year}) async {
    final db = await _db;
    final result = await db.rawQuery(
      year == null
          ? 'SELECT COALESCE(SUM(subscription_amount), 0) AS total FROM subscription_payments WHERE voided_at IS NULL AND member_id = ?'
          : 'SELECT COALESCE(SUM(subscription_amount), 0) AS total FROM subscription_payments WHERE voided_at IS NULL AND member_id = ? AND payment_year = ?',
      year == null ? [memberId] : [memberId, year],
    );
    return (result.first['total'] as num).toDouble();
  }

  Future<List<Map<String, Object?>>> monthlyStatus(
      int memberId, int year) async {
    final db = await _db;
    final settings = await getSettings();
    await _ensureDues(db, memberId, year, settings['monthly_amount'] ?? 100);
    return db.rawQuery(
        '''SELECT d.id,d.due_year,d.due_month,d.amount,COALESCE(SUM(a.allocated_amount),0) paid FROM subscription_dues d LEFT JOIN payment_allocations a ON a.due_id=d.id WHERE d.member_id=? AND d.due_year=? GROUP BY d.id ORDER BY d.due_month''',
        [memberId, year]);
  }

  Future<String?> firstPaymentDate(int memberId) async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT MIN(payment_date) AS d FROM subscription_payments WHERE voided_at IS NULL AND member_id = ? AND payment_date IS NOT NULL',
      [memberId],
    );
    return result.first['d'] as String?;
  }

  Future<double> regionalShareIncomeForYear(int year,
      {required double regionalSharePercent}) async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COALESCE(SUM(subscription_amount), 0) AS total FROM subscription_payments WHERE voided_at IS NULL AND payment_year = ? AND direct_to_executive = 0',
      [year],
    );
    final total = (result.first['total'] as num).toDouble();
    return total * (regionalSharePercent / 100);
  }

  /// حصة الجهوي من المداخيل مقسَّمة شهريًا لسنة معينة — تُستخدم في
  /// التقرير التحليلي المفصَّل للصندوق.
  Future<Map<int, double>> regionalShareIncomeByMonth(int year,
      {required double regionalSharePercent}) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''SELECT payment_month, COALESCE(SUM(subscription_amount), 0) AS total
         FROM subscription_payments
         WHERE voided_at IS NULL AND payment_year = ? AND direct_to_executive = 0 AND payment_month IS NOT NULL
         GROUP BY payment_month''',
      [year],
    );
    final result = <int, double>{for (var m = 1; m <= 12; m++) m: 0};
    for (final row in rows) {
      final month = row['payment_month'] as int?;
      if (month == null || month < 1 || month > 12) continue;
      result[month] =
          (row['total'] as num).toDouble() * (regionalSharePercent / 100);
    }
    return result;
  }

  /// تركيبة مداخيل الاشتراكات لسنة معينة: الإجمالي المُحصَّل، ما
  /// ذهب مباشرة للتنفيذي، وما تبقى وخضع لتوزيع تنفيذي/جهوي.
  Future<
          ({
            double totalCollected,
            double directToExecutive,
            double regionalEligible,
            double regionalShare,
            double executiveShare
          })>
      incomeCompositionForYear(int year,
          {required double regionalSharePercent,
          required double executiveSharePercent}) async {
    final db = await _db;
    final totalRow = await db.rawQuery(
      'SELECT COALESCE(SUM(subscription_amount), 0) AS total FROM subscription_payments WHERE voided_at IS NULL AND payment_year = ?',
      [year],
    );
    final directRow = await db.rawQuery(
      'SELECT COALESCE(SUM(subscription_amount), 0) AS total FROM subscription_payments WHERE voided_at IS NULL AND payment_year = ? AND direct_to_executive = 1',
      [year],
    );
    final total = (totalRow.first['total'] as num).toDouble();
    final direct = (directRow.first['total'] as num).toDouble();
    final eligible = total - direct;
    return (
      totalCollected: total,
      directToExecutive: direct,
      regionalEligible: eligible,
      regionalShare: eligible * (regionalSharePercent / 100),
      executiveShare: direct + eligible * (executiveSharePercent / 100),
    );
  }

  Future<void> _audit(DatabaseExecutor db, String action, String entity,
      int? entityId, String details) async {
    await db.insert('audit_log', {
      'action': action,
      'entity': entity,
      'entity_id': entityId,
      'details': details,
      'created_at': DateTime.now().toIso8601String(),
    });
  }
}
