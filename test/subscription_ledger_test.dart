import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/services/subscription_ledger.dart';

Member member({
  String status = 'active',
  String? statusDate,
  String registered = '2026-01-01',
  String? joinedOn,
}) => Member(
  id: 1,
  name: 'اختبار',
  districtId: 1,
  institutionId: 1,
  membershipStatus: status,
  statusDate: statusDate,
  createdAt: registered,
  joinedOn: joinedOn,
  updatedAt: '2026-01-01',
);

void main() {
  test(
    'an unpaid member still accrues; booked dues and historic rates win',
    () {
      final result = SubscriptionLedger.calculate(
        member: member(),
        asOf: DateTime(2026, 3, 9),
        rates: {202601: 100, 202602: 125},
        bookedDues: {202601: 90},
        allocations: {},
        fallbackMonthlyRate: 150,
        received: 0,
        allocatedAcrossAllPeriods: 0,
      );
      expect(result.months.map((month) => month.amount), [90, 125, 150]);
      expect(result.due, 365);
      expect(result.settled, 0);
      expect(result.remaining, 365);
    },
  );

  test(
    'uses per-month allocations across year boundaries and separates credits',
    () {
      final result = SubscriptionLedger.calculate(
        member: member(),
        asOf: DateTime(2027, 1, 10),
        rates: {202612: 100, 202701: 130},
        bookedDues: {},
        allocations: {202612: 150, 202701: 95, 202702: 90},
        fallbackMonthlyRate: 0,
        received: 385,
        allocatedAcrossAllPeriods: 335,
      );
      expect(result.months.last.amount, 130);
      expect(result.settled, 195);
      expect(result.remaining, 35);
      expect(result.unallocated, 50);
    },
  );

  test(
    'status date never advances a historical report and limits later accrual',
    () {
      SubscriptionLedger ledger(DateTime asOf) => SubscriptionLedger.calculate(
        member: member(status: 'suspended', statusDate: '2026-04-01'),
        asOf: asOf,
        rates: {},
        bookedDues: {},
        allocations: {},
        fallbackMonthlyRate: 100,
        received: 0,
        allocatedAcrossAllPeriods: 0,
      );
      expect(ledger(DateTime(2026, 2, 4)).months.length, 2);
      expect(ledger(DateTime(2026, 10, 4)).months.length, 4);
      expect(ledger(DateTime(2025, 12, 31)).months, isEmpty);
    },
  );

  test('legacy record created late still owes January through December', () {
    final result = SubscriptionLedger.calculate(
      member: member(registered: '2026-09-10'),
      asOf: DateTime(2026, 12, 8),
      rates: {},
      bookedDues: {},
      allocations: {},
      fallbackMonthlyRate: 100,
      received: 400,
      allocatedAcrossAllPeriods: 0,
      receiptsByYear: {2025: 500, 2026: 400},
    );
    expect(result.months.length, 12);
    expect(result.due, 1200);
    expect(result.remaining, 800);
    expect(
      firstSubscriptionMonth(member(joinedOn: '2025-12-31')),
      DateTime(2026),
    );
    expect(
      firstSubscriptionMonth(member(joinedOn: '2026-01-01')),
      DateTime(2026),
    );
    expect(
      firstSubscriptionMonth(member(joinedOn: '2026-12-08')),
      DateTime(2027),
    );
  });

  test('late registration and assigned-year debt rollover', () {
    final result = SubscriptionLedger.calculate(
      member: member(registered: '2026-10-17', joinedOn: '2026-10-17'),
      asOf: DateTime(2027, 1, 10),
      rates: {},
      bookedDues: {},
      allocations: {},
      fallbackMonthlyRate: 100,
      received: 150,
      allocatedAcrossAllPeriods: 0,
      receiptsByYear: {2026: 150},
    );
    expect(result.months.map((m) => periodKey(m.year, m.month)), [
      202611,
      202612,
      202701,
    ]);
    expect(result.due, 300);
    expect(result.settled, 150);
    expect(result.remaining, 150);
    expect(result.unallocated, 0);
  });

  test('uses actual receipt date even when assigned to a different year', () {
    const receipt = SubscriptionPayment(
      paymentYear: 2026,
      paymentMonth: 12,
      paymentDate: '2027-01-03',
      createdAt: '2027-01-03',
    );
    const oldReceipt = SubscriptionPayment(
      paymentYear: 2028,
      paymentMonth: 2,
      createdAt: '2029-01-01',
    );
    expect(paymentReportDate(receipt), DateTime(2027, 1, 3));
    expect(paymentReportDate(oldReceipt), DateTime(2028, 2, 29));
  });
}
