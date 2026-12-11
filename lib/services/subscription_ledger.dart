import '../models/member.dart';
import '../models/subscription_payment.dart';
import 'subscription_calculator.dart';

/// Year and month represented as YYYYMM, preserving chronological order.
int periodKey(int year, int month) => year * 100 + month;

DateTime calendarDay(DateTime date) =>
    DateTime(date.year, date.month, date.day);

/// Cash reporting uses the actual payment date when available. Old import
/// rows may only specify a year/month: use the end of that period so the
/// payment is not shown in a historical report before it can be dated.
DateTime paymentReportDate(SubscriptionPayment payment) {
  final date = DateTime.tryParse(payment.paymentDate ?? '');
  if (date != null) return calendarDay(date);
  final month = payment.paymentMonth;
  if (month != null && month >= 1 && month <= 12) {
    return DateTime(payment.paymentYear, month + 1, 0);
  }
  return DateTime(payment.paymentYear, 12, 31);
}

/// Missing actual day and month: credit an already-recorded receipt once
/// the record exists, without inventing its cash receipt date in exports.
DateTime ledgerReceiptDate(SubscriptionPayment payment) {
  if (DateTime.tryParse(payment.paymentDate ?? '') != null ||
      (payment.paymentMonth != null &&
          payment.paymentMonth! >= 1 &&
          payment.paymentMonth! <= 12)) {
    return paymentReportDate(payment);
  }
  final recorded = DateTime.tryParse(payment.createdAt);
  return recorded == null ? paymentReportDate(payment) : calendarDay(recorded);
}

DateTime firstSubscriptionMonth(Member member) {
  final baseline = DateTime(subscriptionBaselineYear);
  final explicit = DateTime.tryParse(member.joinedOn ?? '');
  // Imported/legacy members without a confirmed enrollment date start
  // in January 2026. Record creation is not evidence of late enrollment.
  if (explicit == null || !calendarDay(explicit).isAfter(baseline)) {
    return baseline;
  }
  return DateTime(explicit.year, explicit.month + 1);
}

class SubscriptionMonth {
  final int year;
  final int month;
  final int amount;
  final int allocated;

  const SubscriptionMonth({
    required this.year,
    required this.month,
    required this.amount,
    required this.allocated,
  });

  int get remaining => amount > allocated ? amount - allocated : 0;
}

class SubscriptionLedger {
  final List<SubscriptionMonth> months;
  final int received;
  final int unallocated;

  const SubscriptionLedger({
    required this.months,
    required this.received,
    required this.unallocated,
  });

  int get due => months.fold(0, (sum, row) => sum + row.amount);
  int get settled => months.fold(0, (sum, row) => sum + row.allocated);
  int get remaining => months.fold(0, (sum, row) => sum + row.remaining);

  /// The report is a snapshot, never a writer. A stored member-specific due
  /// wins over the period rate; the configured fallback applies only where
  /// neither exists. Production reports allocate receipts by assigned year
  /// to eligible dues oldest-first, independently of stale allocation rows.
  static SubscriptionLedger calculate({
    required Member member,
    required DateTime asOf,
    required Map<int, int> rates,
    required Map<int, int> bookedDues,
    required Map<int, int> allocations,
    required int fallbackMonthlyRate,
    required int received,
    required int allocatedAcrossAllPeriods,
    Map<int, int>? receiptsByYear,
    Map<int, int> annualDues = const {},
  }) {
    final start = firstSubscriptionMonth(member);
    final ref = calendarDay(asOf);
    final statusDate = DateTime.tryParse(member.statusDate ?? '');
    final cutoff = member.membershipStatus != 'active' && statusDate != null
        ? calendarDay(statusDate)
        : ref;
    // Original policy includes the month of suspension. Later status dates
    // must not pull earlier historical snapshots forward.
    final end = cutoff.isBefore(ref) ? cutoff : ref;
    final months = <SubscriptionMonth>[];
    final balances = <int, int>{
      for (final entry in (receiptsByYear ?? <int, int>{}).entries)
        if (entry.key >= subscriptionBaselineYear) entry.key: entry.value,
    };
    var month = start;
    while (!month.isAfter(end)) {
      final key = periodKey(month.year, month.month);
      final annual = annualDues[month.year];
      final isFirstEligibleMonth = month.year == start.year
          ? month.month == start.month
          : month.month == 1;
      final amount = annual == null
          ? (bookedDues[key] ?? rates[key] ?? fallbackMonthlyRate)
          : (isFirstEligibleMonth ? annual : 0);
      // Never let an over-allocation or credit on one month offset a
      // different month in this view.
      final due = amount < 0 ? 0 : amount;
      final paid =
          (receiptsByYear == null
                  ? allocations[key] ?? 0
                  : balances[month.year] ?? 0)
              .clamp(0, due)
              .toInt();
      if (receiptsByYear != null) {
        balances[month.year] = (balances[month.year] ?? 0) - paid;
      }
      months.add(
        SubscriptionMonth(
          year: month.year,
          month: month.month,
          amount: due,
          allocated: paid,
        ),
      );
      month = DateTime(month.year, month.month + 1);
    }
    return SubscriptionLedger(
      months: List.unmodifiable(months),
      received: receiptsByYear == null
          ? received
          : receiptsByYear.entries
                .where((entry) => entry.key >= subscriptionBaselineYear)
                .fold(0, (sum, entry) => sum + entry.value),
      unallocated: receiptsByYear == null
          ? received - allocatedAcrossAllPeriods
          : balances.values.fold(0, (sum, amount) => sum + amount),
    );
  }
}

const int subscriptionBaselineYear = 2026;
const int defaultMonthlySubscription = 100;

bool countsInSubscriptionLedger(SubscriptionPayment payment, DateTime asOf) =>
    payment.paymentYear >= subscriptionBaselineYear &&
    !ledgerReceiptDate(payment).isAfter(calendarDay(asOf));

Map<int, int> readSubscriptionPeriodAmounts(Object? rows) {
  if (rows == null) return {};
  return {
    for (final row in rows as List)
      periodKey(
        (row['due_year'] as num).toInt(),
        (row['due_month'] as num).toInt(),
      ): ledgerUnits(
        row['amount'],
      ),
  };
}

int ledgerUnits(Object? value) =>
    value is num ? MoneyUtils.toMinorUnits(value) : 0;

Map<int, int> readAnnualDues(Object? rows) => {
  if (rows is List)
    for (final row in rows)
      (row['due_year'] as num).toInt(): ledgerUnits(row['amount']),
};
