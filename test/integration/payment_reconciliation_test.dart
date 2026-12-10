import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/repositories/subscription_repository.dart';
import 'package:tam_mobile/services/cloud_service.dart';
import 'package:tam_mobile/services/permission_service.dart';

import 'test_helper.dart';

void main() {
  late Directory temp;
  late int member;
  final repo = SubscriptionRepository();
  final now = DateTime.utc(2026, 3, 1).toIso8601String();

  setUp(() async {
    temp = await openFreshTestDatabase();
    final db = await AppDatabase.instance.database;
    final admin =
        (await db.query('users', where: 'username=?', whereArgs: ['admin']))
            .single;
    PermissionService.currentUser = AppUser.fromMap(admin);
    final district = await db
        .insert('districts', {'name': 'Synthetic district', 'created_at': now});
    final institution = await db.insert('institutions', {
      'district_id': district,
      'name': 'Synthetic school',
      'created_at': now
    });
    member = await db.insert('members', {
      'district_id': district,
      'institution_id': institution,
      'name': 'Synthetic member',
      'created_at': now,
      'updated_at': now,
    });
  });

  tearDown(() async {
    PermissionService.currentUser = null;
    await closeTestDatabase(temp);
  });

  Future<int> pull(List<Map<String, dynamic>> rows) async {
    final db = await AppDatabase.instance.database;
    return db.transaction((txn) =>
        CloudService().applyPaymentRows(txn, rows, {'remote-member': member}));
  }

  Map<String, dynamic> payment(
          {String id = 'payment-1',
          String? voidedAt,
          String remoteMember = 'remote-member'}) =>
      {
        'sync_uuid': id,
        'member_id': remoteMember,
        'payment_year': 2026,
        'payment_month': 1,
        'payment_date': '2026-01-10',
        'subscription_amount': 150,
        'card_fee': 0,
        'total_amount': 150,
        'created_at': now,
        'updated_at': now,
        'voided_at': voidedAt,
        'void_reason': voidedAt == null ? null : 'Duplicate entry',
      };

  test('pull rebuilds allocations exactly once and reports unresolved payments',
      () async {
    expect(
        await pull(
            [payment(), payment(id: 'missing', remoteMember: 'unknown')]),
        1);
    expect(await pull([payment()]), 0);
    final active = await repo.paymentsForYear(2026);
    final monthly = await repo.monthlyStatus(member, 2026);
    expect(active, hasLength(1));
    expect(monthly[0]['paid'], 100);
    expect(monthly[1]['paid'], 50);
  });

  test(
      'a confirmed void keeps the ledger row but removes it from active totals',
      () async {
    await pull([payment()]);
    final db = await AppDatabase.instance.database;
    final active = (await repo.paymentsForYear(2026)).single;
    expect(await repo.voidPayment(active.id!, reason: 'Duplicate entry'), 1);
    await pull([payment()]);
    expect(await repo.paymentsForYear(2026), isEmpty);
    expect(await repo.totalSubscriptionPaidByMember(member), 0);
    expect((await db.query('subscription_payments')).single['void_reason'],
        'Duplicate entry');
    expect(await db.query('payment_allocations'), isEmpty);
    expect(
        await db.query('sync_outbox',
            where: "table_name='subscription_payments' AND synced_at IS NULL"),
        hasLength(1));
  });

  test('stale remote payment cannot resurrect a confirmed cancellation', () async {
    await pull([payment()]);
    await pull([payment(voidedAt: '2026-03-02T00:00:00Z')]);
    final delayed = payment()..['updated_at'] = '2026-03-03T00:00:00Z';
    await pull([delayed]);
    expect(await repo.paymentsForMember(member), isEmpty);
    expect(await repo.totalSubscriptionPaidByMember(member), 0);
    final db = await AppDatabase.instance.database;
    expect(await db.query('payment_allocations'), isEmpty);
  });

  test('remote cancellation clears previously imported allocations', () async {
    await pull([payment()]);
    await pull([payment(voidedAt: '2026-03-02T00:00:00Z')]);
    expect((await repo.monthlyStatus(member, 2026))[0]['paid'], 0);
    expect(await repo.paymentsForMember(member), isEmpty);
  });
}
