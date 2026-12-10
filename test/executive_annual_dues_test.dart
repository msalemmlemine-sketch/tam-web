import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/services/subscription_ledger.dart';

void main() {
  SubscriptionLedger calc(String? joinedOn, DateTime asOf,
      {Map<int, int> annual = const {}, Map<int, int> paid = const {}}) {
    return SubscriptionLedger.calculate(
        member: Member(
            id: 1,
            institutionId: 1,
            name: 'Fixture',
            joinedOn: joinedOn,
            districtId: 1,
            createdAt: '2026-01-01',
            updatedAt: '2026-01-01'),
        asOf: asOf,
        rates: {},
        bookedDues: {},
        allocations: {},
        fallbackMonthlyRate: 100,
        received: 0,
        allocatedAcrossAllPeriods: 0,
        receiptsByYear: paid,
        annualDues: annual);
  }

  test('annual dues replace rather than add to the monthly dues', () {
    expect(calc(null, DateTime(2026, 1, 1), annual: {2026: 2400}).due, 2400);
    expect(calc(null, DateTime(2026, 12, 31), annual: {2026: 2400}).due, 2400);
    expect(calc(null, DateTime(2026, 12, 31)).due, 1200);
  });
  test('late member sees full annual due in the first eligible month', () {
    expect(
        calc('2026-05-13', DateTime(2026, 5, 31), annual: {2026: 2400}).due, 0);
    expect(calc('2026-05-13', DateTime(2026, 6, 1), annual: {2026: 2400}).due,
        2400);
  });
  test('settlement stays in the year designated by the payment', () {
    final ledger = calc(null, DateTime(2027, 1, 6),
        annual: {2026: 2400, 2027: 2400}, paid: {2026: 500});
    expect(ledger.due, 4800);
    expect(ledger.remaining, 4300);
    expect(ledger.months.last.remaining, 2400);
  });
}
