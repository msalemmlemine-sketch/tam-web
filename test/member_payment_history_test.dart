import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/services/member_payment_history.dart';
import 'package:tam_mobile/services/subscription_calculator.dart';

SubscriptionPayment payment(int year, double amount, {String? date}) =>
    SubscriptionPayment(
      paymentYear: year,
      paymentDate: date,
      subscriptionAmount: amount,
      createdAt: '2026-12-10',
    );

void main() {
  test('archive remains visible but 400 MRU from 2023 does not reduce 2026',
      () {
    final legacy = payment(2023, 400);
    final split = MemberPaymentHistory.classify([legacy], throughYear: 2026);
    expect(split.archive, [legacy]);
    expect(split.accounted, isEmpty);
    expect(split.paidTowardSubscriptions, 0);
    expect(
        const SubscriptionCalculator().remainingBalance(
          totalDue: 1200,
          totalPaid: split.paidTowardSubscriptions,
        ),
        1200);
  });

  test('classifies by due year and carries unpaid 2026 into the next year', () {
    final old = payment(2024, 400, date: '2026-03-10');
    final arrears = payment(2026, 100, date: '2027-01-28');
    final next = payment(2027, 200, date: '2027-02-01');
    final beyond = payment(2028, 300);
    final split = MemberPaymentHistory.classify(
      [old, arrears, next, beyond],
      throughYear: 2027,
    );
    expect(split.archive, [old]);
    expect(split.accounted, [arrears, next]);
    expect(split.upcoming, [beyond]);
    expect(split.paidTowardSubscriptions, 300);
    expect(() => split.archive.clear(), throwsUnsupportedError);
  });
}
