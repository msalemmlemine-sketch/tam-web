import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/services/fund_service.dart';

import 'test_helper.dart';

void main() {
  late Directory temp;
  const year = 2026;
  const date = '2026-02-07';

  setUp(() async => temp = await openFreshTestDatabase());
  tearDown(() async => closeTestDatabase(temp));

  test('office overview separates direct collections, calculated shares and regional book balance', () async {
    final db = await AppDatabase.instance.database;
    Future<void> payment(
      int amount, {
      bool direct = false,
      bool voided = false,
    }) async {
      await db.insert('subscription_payments', {
        'payment_year': year,
        'payment_month': 2,
        'payment_date': date,
        'subscription_amount': amount,
        'card_fee': 55,
        'total_amount': amount + 55,
        'direct_to_executive': direct ? 1 : 0,
        'voided_at': voided ? date : null,
        'created_at': date,
      });
    }

    await payment(1000);
    await payment(200, direct: true);
    await payment(500, voided: true);
    await db.insert('regional_expenses', {
      'expense_date': date,
      'amount': 50,
      'created_at': date,
    });
    await db.insert('fund_opening_overrides', {
      'year': year,
      'amount': 90,
      'created_at': date,
    });

    final service = FundService();
    final overview = await service.officeFinancesForYear(year);
    expect(
      overview.eligibleForDistribution,
      1000,
      reason: 'excludes fees, direct and voided',
    );
    expect(
      overview.directToExecutive,
      200,
      reason: 'a receipt designation, not a transfer',
    );
    expect(overview.executiveCalculatedShare, 700);
    expect(overview.executiveTotalShare, 900);
    expect(overview.regionalCalculatedShare, 300);
    expect(overview.regionalRecordedExpenses, 50);
    expect(overview.regionalBookBalance, 340, reason: '90 + 300 - 50');
    expect(overview.hasReconciledSplit, isTrue);
    final detail = await service.detailedReportForYear(year);
    expect(detail.offices.executiveTotalShare, overview.executiveTotalShare);
    expect(detail.offices.regionalBookBalance, overview.regionalBookBalance);

    final beforeHistory = await service.officeFinancesForYear(year - 1);
    expect(beforeHistory.regionalBookBalance, 0);
    expect(beforeHistory.executiveCalculatedShare, 0);

    await db.update(
      'subscription_settings',
      {'setting_value': '60'},
      where: 'setting_key = ?',
      whereArgs: ['executive_share_percent'],
    );
    final mismatch = await service.officeFinancesForYear(year);
    expect(mismatch.hasReconciledSplit, isFalse);
  });
}
