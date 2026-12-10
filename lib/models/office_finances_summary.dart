import 'fund_year_summary.dart';

/// A calculated annual allocation, not a ledger of transfers between
/// offices. A direct member payment is not an inter-office remittance.
class OfficeFinancesSummary {
  final FundYearSummary summary;
  final double eligibleForDistribution;
  final double directToExecutive;
  final double executiveSharePercent;
  final double regionalSharePercent;

  const OfficeFinancesSummary({
    required this.summary,
    required this.eligibleForDistribution,
    required this.directToExecutive,
    required this.executiveSharePercent,
    required this.regionalSharePercent,
  });

  int get year => summary.year;
  double get executiveCalculatedShare =>
      eligibleForDistribution * executiveSharePercent / 100;
  double get executiveTotalShare =>
      directToExecutive + executiveCalculatedShare;
  double get regionalCalculatedShare => summary.income;
  double get regionalRecordedExpenses => summary.expenses;
  double get regionalBookBalance => summary.closingBalance;
  bool get hasReconciledSplit =>
      executiveSharePercent >= 0 &&
      executiveSharePercent <= 100 &&
      regionalSharePercent >= 0 &&
      regionalSharePercent <= 100 &&
      (executiveSharePercent + regionalSharePercent - 100).abs() < 0.000001;
}
