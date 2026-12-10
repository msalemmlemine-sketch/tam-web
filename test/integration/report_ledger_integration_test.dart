import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/repositories/member_repository.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/report_service.dart';

import 'test_helper.dart';

void main() {
  const stamp = '2026-01-01';
  late Directory temp;
  late Member member;
  late Member otherMember;
  const admin = AppUser(
    id: 99,
    username: 'admin-test',
    displayName: 'اختبار',
    passwordHash: '',
    passwordSalt: '',
    mustChangePassword: false,
    failedAttempts: 0,
    role: AppRole.administrator,
    isActive: true,
  );

  setUp(() async {
    temp = await openFreshTestDatabase();
    PermissionService.currentUser = admin;
    final db = await AppDatabase.instance.database;
    final district = await db.insert('districts', {
      'name': 'اختبار',
      'created_at': stamp,
    });
    final institution = await db.insert('institutions', {
      'district_id': district,
      'name': 'اختبار المؤسسة',
      'created_at': stamp,
      'updated_at': stamp,
    });
    Future<Member> seedMember(String name) async {
      final data = {
        'district_id': district,
        'institution_id': institution,
        'name': name,
        'created_at': stamp,
        'updated_at': stamp,
      };
      final id = await db.insert('members', data);
      return Member.fromMap({...data, 'id': id});
    }

    member = await seedMember('عضو 1');
    otherMember = await seedMember('عضو 2');
  });

  tearDown(() async {
    PermissionService.currentUser = null;
    await closeTestDatabase(temp);
  });

  test(
    'admin and member agree; historical days, voids, and report reads',
    () async {
      final db = await AppDatabase.instance.database;
      final dueId = await db.insert('subscription_dues', {
        'member_id': member.id,
        'due_year': 2026,
        'due_month': 1,
        'amount': 170,
        'created_at': stamp,
      });
      Future<void> payment(String date, int amount, {String? voided}) async {
        final id = await db.insert('subscription_payments', {
          'member_id': member.id,
          'payment_year': 2026,
          'payment_month': 1,
          'payment_date': date,
          'subscription_amount': amount,
          'total_amount': amount,
          'voided_at': voided,
          'created_at': stamp,
        });
        await db.insert('payment_allocations', {
          'payment_id': id,
          'due_id': dueId,
          'allocated_amount': amount,
          'created_at': stamp,
        });
      }

      await payment('2026-01-04', 40);
      await payment('2026-01-08', 80, voided: '2026-01-09');
      await payment('2026-02-04', 60);
      final asOf = DateTime(2026, 1, 15);
      final reports = ReportService();
      final arrears = await reports.overdueReport(referenceDate: asOf);
      final summary = arrears.singleWhere((row) => row.member.id == member.id);
      expect(summary.totalDue, 170);
      expect(summary.totalPaid, 40);
      expect(summary.remaining, 130);
      final receipts = await reports.paymentsReport(
        from: DateTime(2026),
        through: asOf,
      );
      expect(receipts.map((row) => row.payment.subscriptionAmount), [40]);
      PermissionService.currentUser = AppUser(
        id: 98,
        username: 'member-test',
        displayName: 'عضو',
        passwordHash: '',
        passwordSalt: '',
        mustChangePassword: false,
        failedAttempts: 0,
        role: AppRole.member,
        memberId: member.id,
        isActive: true,
      );
      final ledger = await reports.ledgerForMember(member, referenceDate: asOf);
      expect(ledger.remaining, summary.remaining);
      await expectLater(
        reports.ledgerForMember(otherMember),
        throwsA(isA<StateError>()),
      );
      await expectLater(reports.overdueReport(), throwsA(isA<StateError>()));
      expect(await db.query('subscription_dues'), hasLength(1));
    },
  );
  test('archive excluded, late membership, and prior-year debt receipts',
      () async {
    final db = await AppDatabase.instance.database;
    final late = member.copyWith(joinedOn: '2026-10-14', updatedAt: stamp);
    await db.update('members', {'joined_on': late.joinedOn},
        where: 'id = ?', whereArgs: [member.id]);
    for (final entry in [
      (2025, 500, '2025-12-12'),
      (2026, 100, '2026-12-08'),
      (2026, 50, '2027-01-03')
    ]) {
      await db.insert('subscription_payments', {
        'member_id': member.id,
        'payment_year': entry.$1,
        'subscription_amount': entry.$2,
        'total_amount': entry.$2,
        'payment_date': entry.$3,
        'created_at': entry.$3,
      });
    }
    final reports = ReportService();
    final dec = await reports.ledgerForMember(late,
        referenceDate: DateTime(2026, 12, 8));
    expect(dec.due, 200);
    expect(dec.received, 100);
    expect(dec.remaining, 100);
    final overdue =
        await reports.overdueReport(referenceDate: DateTime(2026, 12, 8));
    expect(overdue.singleWhere((row) => row.member.id == member.id).remaining,
        100);
    final jan = await reports.ledgerForMember(late,
        referenceDate: DateTime(2027, 1, 5));
    expect(jan.due, 300);
    expect(jan.received, 150);
    expect(jan.remaining, 150);
  });

  test(
      'payments journal uses oldest effective date, then ID, with period-end fallback',
      () async {
    final db = await AppDatabase.instance.database;
    Future<int> add(String ref, {String? date, int? month, int year = 2026}) =>
        db.insert('subscription_payments', {
          'member_id': member.id,
          'payment_year': year,
          'payment_month': month,
          'payment_date': date,
          'payment_reference': ref,
          'subscription_amount': 25,
          'total_amount': 25,
          'created_at': stamp,
        });
    await add('LAST', month: 3);
    await add('FIRST', date: '2026-01-02');
    await add('SAME-DATE-1', date: '2026-02-02');
    await add('OTHER-YEAR', date: '2026-01-05', year: 2025);
    await add('SAME-DATE-2', date: '2026-02-02');
    await add('YEAR-ONLY');
    final rows = await ReportService().paymentsReport(
      from: DateTime(2026),
      through: DateTime(2026, 12, 31),
    );
    expect(rows.map((r) => r.payment.paymentReference), [
      'FIRST',
      'OTHER-YEAR',
      'SAME-DATE-1',
      'SAME-DATE-2',
      'LAST',
      'YEAR-ONLY',
    ]);
    expect(rows[4].effectiveDate, DateTime(2026, 3, 31));
    expect(rows[5].effectiveDate, DateTime(2026, 12, 31));
  });

  test('date correction updates dues and queues only a scoped field change',
      () async {
    final repo = MemberRepository();
    final asOf = DateTime(2026, 12, 8);
    final reports = ReportService();
    expect(
        (await reports.ledgerForMember(member, referenceDate: asOf)).due, 1200);
    await repo.updateJoinedOn(member.id!, DateTime(2026, 10, 14));
    final refreshed = (await repo.getById(member.id!))!;
    expect(refreshed.joinedOn, '2026-10-14');
    expect(refreshed.name, member.name);
    expect((await reports.ledgerForMember(refreshed, referenceDate: asOf)).due,
        200);
    expect((await repo.getById(otherMember.id!))!.joinedOn, isNull);
    final db = await AppDatabase.instance.database;
    final pending = await db
        .query('sync_outbox', where: 'table_name = ?', whereArgs: ['members']);
    final payload =
        jsonDecode(pending.single['payload_json']! as String) as Map;
    expect(payload['_joined_on_only'], isTrue);
    expect(payload['joined_on'], '2026-10-14');
    PermissionService.currentUser = null;
    await expectLater(repo.updateJoinedOn(member.id!, DateTime(2026, 1, 1)),
        throwsStateError);
    expect((await repo.getById(member.id!))!.joinedOn, '2026-10-14');
  });
}
