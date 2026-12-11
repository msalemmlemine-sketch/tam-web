import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/repositories/subscription_repository.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/export_service.dart';
import 'package:tam_mobile/services/payment_receipt_service.dart';
import 'package:tam_mobile/services/permission_service.dart';

import 'test_helper.dart';

void main() {
  late Directory temp;
  late int memberId;
  late int otherId;
  final repo = SubscriptionRepository();
  final receipts = PaymentReceiptService();
  final now = DateTime(2026, 3, 20);
  final created = '2026-01-01T00:00:00Z';

  Future<int> payment(int? owner, double subscription, double card,
          {String date = '2026-01-10'}) =>
      repo.recordPayment(SubscriptionPayment(
        memberId: owner,
        memberName: 'منتسب اختباري',
        paymentYear: 2026,
        paymentDate: date,
        subscriptionAmount: subscription,
        cardFee: card,
        totalAmount: subscription + card,
        createdAt: created,
      ));

  AppUser asMember(int id) => AppUser(
        id: 99,
        username: 'fixture',
        displayName: 'عضو اختبار',
        passwordHash: '',
        passwordSalt: '',
        role: AppRole.member,
        memberId: id,
        isActive: true,
        failedAttempts: 0,
        mustChangePassword: false,
      );

  setUp(() async {
    temp = await openFreshTestDatabase();
    PermissionService.currentUser = const AppUser(
        id: 1,
        username: 'admin-test',
        displayName: 'مدير اختبار',
        passwordHash: '',
        passwordSalt: '',
        role: AppRole.administrator,
        failedAttempts: 0,
        mustChangePassword: false);
    final db = await AppDatabase.instance.database;
    final district = await db.insert(
        'districts', {'name': 'دائرة اختبار الوصل', 'created_at': created});
    final school = await db.insert('institutions', {
      'district_id': district,
      'name': 'مؤسسة اختبار الوصل',
      'created_at': created,
      'updated_at': created,
    });
    Future<int> insertMember(String name) => db.insert('members', {
          'district_id': district,
          'institution_id': school,
          'name': name,
          'created_at': created,
          'updated_at': created,
        });
    memberId = await insertMember('منتسب اختبار الوصل');
    otherId = await insertMember('منتسب آخر');
  });

  tearDown(() async {
    PermissionService.currentUser = null;
    await closeTestDatabase(temp);
  });

  test('receipt displays current debt without treating a card fee as repayment',
      () async {
    final id = await payment(memberId, 125, 20);
    final r = await receipts.load(id, asOf: now, issue: true);
    expect(r.payment.totalAmount, 145);
    expect(r.remainingDebt, 175);
    expect(r.debtMessage, contains('175'));
    expect(r.dateLabel, '2026-03-20');
    expect(r.receiptNumber, isNotEmpty);
    expect((await receipts.load(id, asOf: now)).receiptNumber, r.receiptNumber);

    final db = await AppDatabase.instance.database;
    const names = {
      'organization_secretary_name': 'اسم تجريبي للتنظيم',
      'finance_secretary_name': 'اسم تجريبي للمالية',
      'regional_captain_name': 'اسم تجريبي للتنسيق',
    };
    for (final entry in names.entries) {
      await db.insert(
          'settings', {'setting_key': entry.key, 'setting_value': entry.value});
    }
    final bytes = await ExportService().paymentReceiptPdf(r);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
    if (Platform.environment['WRITE_RECEIPT_SAMPLE'] case final filePath?) {
      await File(filePath).writeAsBytes(bytes, flush: true);
    }
  });

  test('reopen and reprint preserve the original number, date and balance',
      () async {
    final id = await payment(memberId, 125, 20);
    final first = await receipts.load(id, asOf: now, issue: true);
    expect(first.provisional, isFalse);
    await payment(memberId, 75, 0, date: '2026-03-24');
    await AppDatabase.instance.close();
    final reprint = await PaymentReceiptService()
        .load(id, asOf: DateTime(2026, 4, 8), issue: true);
    expect(reprint.receiptNumber, first.receiptNumber);
    expect(reprint.dateLabel, first.dateLabel);
    expect(reprint.remainingDebt, first.remainingDebt);
    if (Platform.environment['WRITE_REPRINT_SAMPLE'] case final filePath?) {
      final bytes = await ExportService().paymentReceiptPdf(reprint);
      await File(filePath).writeAsBytes(bytes, flush: true);
    }
  });

  test('remaining note distinguishes fully settled from unknown', () async {
    final paid = await payment(memberId, 300, 0);
    final unlinked = await payment(null, 35, 0);
    expect((await receipts.load(paid, asOf: now)).remainingDebt, 0);
    final withoutMember = await receipts.load(unlinked, asOf: now);
    expect(withoutMember.remainingDebt, isNull);
    expect(withoutMember.debtMessage, contains('غير متاح'));
  });

  test(
      'an active member can see only their own receipt, never a voided payment',
      () async {
    final mine = await payment(memberId, 30, 0);
    final theirs = await payment(otherId, 90, 0);
    final cancelled = await payment(memberId, 40, 0);
    await (await AppDatabase.instance.database).update(
        'subscription_payments', {'voided_at': created},
        where: 'id = ?', whereArgs: [cancelled]);
    PermissionService.currentUser = asMember(memberId);
    expect((await receipts.load(mine, asOf: now)).payment.id, mine);
    await expectLater(receipts.load(theirs, asOf: now), throwsStateError);
    await expectLater(receipts.load(cancelled, asOf: now), throwsStateError);
    PermissionService.currentUser = null;
    await expectLater(receipts.load(mine, asOf: now), throwsStateError);
  });
}
