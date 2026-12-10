import '../models/subscription_payment.dart';

/// Classify by the year a payment was assigned to, not by its receipt date.
class MemberPaymentHistory {
  static const firstAccountingYear = 2026;

  final List<SubscriptionPayment> accounted;
  final List<SubscriptionPayment> archive;
  final List<SubscriptionPayment> upcoming;

  MemberPaymentHistory._(this.accounted, this.archive, this.upcoming);

  factory MemberPaymentHistory.classify(
    Iterable<SubscriptionPayment> payments, {
    required int throughYear,
  }) {
    final accounted = <SubscriptionPayment>[];
    final archive = <SubscriptionPayment>[];
    final upcoming = <SubscriptionPayment>[];
    for (final payment in payments) {
      if (payment.paymentYear < firstAccountingYear) {
        archive.add(payment);
      } else if (payment.paymentYear > throughYear) {
        upcoming.add(payment);
      } else {
        accounted.add(payment);
      }
    }
    return MemberPaymentHistory._(
      List.unmodifiable(accounted),
      List.unmodifiable(archive),
      List.unmodifiable(upcoming),
    );
  }

  double get paidTowardSubscriptions =>
      accounted.fold(0.0, (sum, p) => sum + p.subscriptionAmount);
}
