import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/payment_analysis.dart';
import 'collection_analysis_fixture.dart';

void main() {
  test(
    'financial data, rankings, monthly allocations, exclusions and draft rules',
    verifyFixture,
  );

  test('operation detail reconciles to exact subscription receipts and archived totals', () {
    final rows = [
      for (final p in payments)
        if (p['id'] == 'p1')
          {...p, 'sync_uuid': 'fixture-key1', 'payment_method': 'masrifi'}
        else p,
      {...pay('archive', 'm5', 75, '2026-02-05', card: 25),
        'payment_method': 'bankily', 'sync_uuid': 'fixture-key2'},
      {...pay('unknown', null, 20, '2026-02-06'),
        'member_name': 'اسم تجريبي غير مربوط', 'payment_method': 'cash'},
      pay('estimated', 'm2', 10, null, month: 2),
    ];
    final namedMembers = [
      for (final m in members)
        {...m, 'name': 'منتسب تجريبي  ${m['id']}'},
    ];
    final report = CollectionAnalysis.calculate(
      from: DateTime(2026, 2), through: DateTime(2026, 2, 28),
      districtRows: districts, institutionRows: institutions,
      memberRows: namedMembers, paymentRows: rows,
      policy: const CollectionPolicy(monthly: 100),
      source: 'تجربة',
    );
    expect(report.operations.length, 5);
    expect(report.operations.fold<int>(0, (sum, op) => sum + op.amount), 355);
    expect(report.total.subscription, 355);
    expect(report.total.receipts, 5);
    expect(report.total.averageOperation, 71);
    expect(report.total.settlementParticipationRate, 75);
    expect(report.total.registeredMembers, 5);
    expect(report.total.archivedMembers, 1);
    expect(report.total.archivedReceipts, 1);
    expect(report.total.archivedSubscription, 75);
    expect(report.archivedSubscription, 75);
    expect(report.archivedReceipts, 1);
    final first = report.operations.first;
    expect(first.recordId, 'p1');
    expect(first.memberName, 'منتسب تجريبي  m1');
    expect(first.institutionName, 'المؤسسة الصغيرة');
    expect(first.districtName, 'المقاطعة الأولى');
    expect(first.method, 'مصرفي');
    expect(first.receiptNumber, 'fixture-key1');
    expect(first.amount, 200); // no card fee
    expect(first.dateLabel, '2026-02-01');
    final archived = report.operations.singleWhere((op) => op.archived);
    expect(archived.method, 'بنكيلي');
    expect(archived.amount, 75);
    expect(report.operations.singleWhere((op) => op.recordId == 'unknown').memberName,
      'اسم تجريبي غير مربوط');
    expect(report.operations.last.estimated, true);
    expect(report.operations.last.dateLabel, contains('تبويب تقديري'));
    expect(report.operations.last.receiptNumber, 'غير متاح');
    expect(report.findings.join(' '), contains('تسوية جزئية: 1'));
    expect(report.findings.join(' '), contains('عدد المنتسبين المؤرشفين وقت التقاط البيانات: 1'));
    expect(report.institutions.singleWhere((g) => g.id == 'i4').noDueReason,
      'لا يوجد بها منتسب');
    final subtotal = CollectionGroup.subtotal('اختبار', report.districts);
    expect(subtotal.archivedSubscription, report.total.archivedSubscription);
    expect(subtotal.archivedReceipts, report.total.archivedReceipts);
    expect(subtotal.registeredMembers, report.total.registeredMembers);
  });

  test('distinguishes an empty institution from present members without dues', () {
    final zero = fixture(rows: [], policy: const CollectionPolicy(monthly: 0));
    expect(zero.institutions.singleWhere((g) => g.id == 'i4').noDueReason,
      'لا يوجد بها منتسب');
    expect(zero.institutions.singleWhere((g) => g.id == 'i1').noDueReason,
      contains('لها منتسبون'));
    expect(zero.total.averageOperation, isNull);
    expect(zero.total.settlementParticipationRate, isNull);
    final inconsistent = CollectionAnalysis.calculate(
      from: DateTime(2026), through: DateTime(2026, 1, 31),
      districtRows: districts, institutionRows: institutions,
      memberRows: [member('wrongDistrict', 'd1', 'i4')],
      paymentRows: [], policy: const CollectionPolicy(monthly: 0), source: 'تجربة',
    );
    final assigned = inconsistent.institutions.singleWhere((g) => g.id == 'i4');
    expect(assigned.registeredMembers, 1);
    expect(assigned.noDueReason, contains('إسناده'));
  });

  test('incomplete scoped snapshots never expose operation detail', () {
    final report = CollectionAnalysis.calculate(
      from: DateTime(2026, 2), through: DateTime(2026, 2, 28),
      districtRows: districts, institutionRows: institutions,
      memberRows: members, paymentRows: payments,
      policy: const CollectionPolicy(monthly: 100), source: 'نطاق تجريبي',
      operationDetailsAvailable: false, populationComplete: false,
    );
    expect(report.total.subscription, 250);
    expect(report.operations, isEmpty);
    expect(report.operationDetailsAvailable, false);
    expect(report.populationComplete, false);
    expect(report.findings.join(' '), contains('لا يتيح نطاق البيانات'));
    expect(report.findings.join(' '), isNot(contains('عدد المنتسبين المؤرشفين وقت')));
  });

  test('previous month delta requires both months fully covered', () {
    final report = fixture(from: DateTime(2026), through: DateTime(2026, 2, 28));
    expect(report.previousMonthChange(0), isNull);
    expect(report.previousMonthChange(1), -50);
    final partial = fixture(from: DateTime(2026), through: DateTime(2026, 2, 10));
    expect(partial.previousMonthChange(1), isNull);
    final partialPrior = fixture(from: DateTime(2026, 1, 5), through: DateTime(2026, 2, 28));
    expect(partialPrior.previousMonthChange(1), isNull);
  });
}
