import '../models/fund_year_summary.dart';
import '../models/office_finances_summary.dart';
import '../models/regional_expense.dart';
import '../repositories/fund_repository.dart';
import '../repositories/subscription_repository.dart';

export '../models/office_finances_summary.dart';

/// يحسب سلسلة الأرصدة السنوية المرحّلة للصندوق الجهوي — المفهوم
/// الجديد المتفق عليه صراحةً مع المستخدم (البند رقم ١ من نقاط
/// الفحص): كل سنة رصيدها الافتتاحي = الرصيد الختامي للسنة السابقة،
/// ولا يُخفي اختيار سنة معينة الرصيد المرحَّل من قبلها.
///
/// الحساب تراكمي وتلقائي بالكامل انطلاقًا من أقدم سنة نشاط، إلا
/// إذا وُجد رصيد افتتاحي يدوي (fund_opening_overrides) لسنة معينة
/// — وعندها يُستخدم كنقطة انطلاق بدل الاعتماد على ما قبلها (يُفيد
/// عند بدء استخدام التطبيق دون تسجيل كل التاريخ المالي القديم).
class FundService {
  FundService({
    FundRepository? fundRepository,
    SubscriptionRepository? subscriptionRepository,
  })  : _fundRepo = fundRepository ?? FundRepository(),
        _subRepo = subscriptionRepository ?? SubscriptionRepository();

  final FundRepository _fundRepo;
  final SubscriptionRepository _subRepo;

  /// يحسب ملخص سنة واحدة، مع بناء كل السنوات السابقة أولًا لضمان
  /// أن الرصيد الافتتاحي صحيح ومرحَّل بشكل متسلسل.
  Future<FundYearSummary> summaryForYear(int year) async {
    final chain = await yearsChain(upTo: year);
    return chain.last;
  }

  /// يبني قائمة بملخصات كل السنوات من أقدم سنة نشاط (أو من أقرب
  /// رصيد افتتاحي يدوي) حتى السنة المطلوبة، بالترتيب الزمني.
  Future<List<FundYearSummary>> yearsChain({required int upTo}) async {
    final settings = await _subRepo.getSettings();
    return _yearsChain(
      upTo: upTo,
      regionalPct: settings['regional_share_percent'] ?? 30.0,
    );
  }

  Future<List<FundYearSummary>> _yearsChain({
    required int upTo,
    required double regionalPct,
    double? selectedIncome,
  }) async {
    final earliest = await _fundRepo.earliestActivityYear();
    final startYear = earliest != null && earliest < upTo ? earliest : upTo;

    final results = <FundYearSummary>[];
    double runningBalance = 0;

    for (var year = startYear; year <= upTo; year++) {
      final override = await _fundRepo.openingOverrideForYear(year);
      // Pre-2026 balances remain accessible in the archive, without
      // silently adding them to the new accounting period.
      final opening = override ?? (year == 2026 ? 0.0 : runningBalance);

      final income = year == upTo && selectedIncome != null
          ? selectedIncome
          : await _subRepo.regionalShareIncomeForYear(
              year,
              regionalSharePercent: regionalPct,
            );
      final expenses = await _fundRepo.totalExpensesForYear(year);

      final summary = FundYearSummary(
        year: year,
        openingBalance: opening,
        income: income,
        expenses: expenses,
        openingIsManualOverride: override != null,
      );
      results.add(summary);
      runningBalance = summary.closingBalance;
    }

    return results;
  }

  /// Cash received by each office cannot be inferred from member receipts.
  /// The executive direct receipts are explicit; share and regional balance
  /// are calculated, with no claim that office-to-office transfers occurred.
  Future<OfficeFinancesSummary> officeFinancesForYear(int year) async =>
      (await _annualOfficeSummary(year)).offices;

  Future<({OfficeFinancesSummary offices, List<FundYearSummary> chain})>
      _annualOfficeSummary(int year) async {
    final settings = await _subRepo.getSettings();
    final regionalPct = settings['regional_share_percent'] ?? 30.0;
    final executivePct = settings['executive_share_percent'] ?? 70.0;
    final composition = await _subRepo.incomeCompositionForYear(
      year,
      regionalSharePercent: regionalPct,
      executiveSharePercent: executivePct,
    );
    final chain = await _yearsChain(
      upTo: year,
      regionalPct: regionalPct,
      selectedIncome: composition.regionalShare,
    );
    return (
      offices: OfficeFinancesSummary(
        summary: chain.last,
        eligibleForDistribution: composition.regionalEligible,
        directToExecutive: composition.directToExecutive,
        executiveSharePercent: executivePct,
        regionalSharePercent: regionalPct,
      ),
      chain: chain,
    );
  }

  /// يبني تقريرًا تفصيليًا تحليليًا شاملًا لسنة معينة: الملخص
  /// السنوي، التفصيل الشهري للمداخيل والمصاريف، توزيع المصاريف
  /// حسب الفئة، تركيبة المداخيل (مباشر للتنفيذي/حصة جهوية/حصة
  /// تنفيذي)، وسلسلة الأرصدة عبر كل السنوات للمقارنة التاريخية.
  Future<FundDetailedReport> detailedReportForYear(int year) async {
    final (:offices, :chain) = await _annualOfficeSummary(year);

    final monthlyIncome = await _subRepo.regionalShareIncomeByMonth(
      year,
      regionalSharePercent: offices.regionalSharePercent,
    );
    final monthlyExpenses = await _fundRepo.expensesByMonthForYear(year);
    final categoryBreakdown = await _fundRepo.expensesByCategoryForYear(year);
    final expenses = await _fundRepo.expensesForYear(year);

    return FundDetailedReport(
      summary: offices.summary,
      yearsChain: chain,
      monthlyIncome: monthlyIncome,
      monthlyExpenses: monthlyExpenses,
      categoryBreakdown: categoryBreakdown,
      offices: offices,
      totalCollected:
          offices.eligibleForDistribution + offices.directToExecutive,
      directToExecutive: offices.directToExecutive,
      regionalEligible: offices.eligibleForDistribution,
      executiveShare: offices.executiveTotalShare,
      expenses: expenses,
    );
  }
}

/// حزمة بيانات التقرير التحليلي الشامل للصندوق — سنة واحدة مع كل
/// أبعاد التحليل المطلوبة (شهري، فئوي، تركيبة المداخيل، تاريخي).
class FundDetailedReport {
  final FundYearSummary summary;
  final OfficeFinancesSummary offices;
  final List<FundYearSummary> yearsChain;
  final Map<int, double> monthlyIncome;
  final Map<int, double> monthlyExpenses;
  final Map<String, double> categoryBreakdown;
  final double totalCollected;
  final double directToExecutive;
  final double regionalEligible;
  final double executiveShare;
  final List<RegionalExpense> expenses;

  const FundDetailedReport({
    required this.summary,
    required this.offices,
    required this.yearsChain,
    required this.monthlyIncome,
    required this.monthlyExpenses,
    required this.categoryBreakdown,
    required this.totalCollected,
    required this.directToExecutive,
    required this.regionalEligible,
    required this.executiveShare,
    required this.expenses,
  });
}
