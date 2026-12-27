import '../models/member.dart';
import '../models/payment_method.dart';
import 'collection_followups.dart';
import '../models/subscription_payment.dart';
import 'subscription_ledger.dart';

/// Uses current recorded institutional assignment; no claim of a historical
/// institution or an actual cash date where the source record lacks one.
class CollectionGroup {
  final String id;
  final String name;
  final String district;
  final bool known;
  int members = 0, eligible = 0, fullyPaid = 0, partiallyPaid = 0, unpaid = 0;
  // All currently recorded memberships, including archived records.
  // Unlike the existing ledger population, registered membership counts
  // follow the raw institution/district ID even if geography is inconsistent.
  int registeredMembers = 0, archivedMembers = 0;
  int archivedReceipts = 0, archivedSubscription = 0;
  int due = 0, settled = 0, allocatedCredit = 0;
  int cumulativeDue = 0, cumulativeSettled = 0;
  int receipts = 0, subscription = 0;
  int undated = 0;
  CollectionGroup(this.id, this.name, this.district, {this.known = true});

  int get remaining => due - settled;
  int get cumulativeDebt => cumulativeDue - cumulativeSettled;
  int get priorDebt => cumulativeDebt - remaining;
  double? get collectionRate => due == 0 ? null : settled * 100 / due;
  double? get memberRate => eligible == 0 ? null : fullyPaid * 100 / eligible;
  double? get settlementParticipationRate =>
      eligible == 0 ? null : (fullyPaid + partiallyPaid) * 100 / eligible;
  double? get averageOperation =>
      receipts == 0 ? null : subscription / receipts;
  String get noDueReason {
    if (due > 0) return 'لها مستحقات';
    if (!known) return 'الإسناد الجغرافي غير محدد';
    if (registeredMembers == 0) return 'لا يوجد بها منتسب';
    if (archivedMembers == registeredMembers)
      return 'جميع المنتسبين المسجلين مؤرشفون';
    if (members == 0) return 'يوجد منتسب مسجل؛ إسناده الجغرافي يحتاج مراجعة';
    return 'لها منتسبون؛ لا مستحقات مثبتة في دفتر السنة حتى نهاية الفترة';
  }
  String get label => district.isEmpty ? name : '$name - $district';
  void addLedger(SubscriptionLedger l) {
    members++;
    if (l.due > 0) {
      eligible++;
      if (l.remaining == 0) {
        fullyPaid++;
      } else if (l.settled > 0) {
        partiallyPaid++;
      } else {
        unpaid++;
      }
    }
    due += l.due;
    settled += l.settled;
    allocatedCredit += l.unallocated;
  }

  /// Aggregates the displayed subset without recomputing or changing a ledger.
  static CollectionGroup subtotal(String label, Iterable<CollectionGroup> rows) {
    final result = CollectionGroup('subtotal', label, '');
    for (final g in rows) {
      result.members += g.members;
      result.registeredMembers += g.registeredMembers;
      result.archivedMembers += g.archivedMembers;
      result.archivedReceipts += g.archivedReceipts;
      result.archivedSubscription += g.archivedSubscription;
      result.eligible += g.eligible;
      result.fullyPaid += g.fullyPaid;
      result.partiallyPaid += g.partiallyPaid;
      result.unpaid += g.unpaid;
      result.due += g.due;
      result.settled += g.settled;
      result.allocatedCredit += g.allocatedCredit;
      result.cumulativeDue += g.cumulativeDue;
      result.cumulativeSettled += g.cumulativeSettled;
      result.receipts += g.receipts;
      result.subscription += g.subscription;
      result.undated += g.undated;
    }
    return result;
  }

  void addCumulative(SubscriptionLedger ledger) {
    cumulativeDue += ledger.due;
    cumulativeSettled += ledger.settled;
  }

  void addPayment(SubscriptionPayment p, {
    required bool estimated,
    bool archived = false,
  }) {
    receipts++;
    subscription += ledgerUnits(p.subscriptionAmount);
    if (estimated) undated++;
    if (archived) {
      archivedReceipts++;
      archivedSubscription += ledgerUnits(p.subscriptionAmount);
    }
  }

  void addRegisteredMember({required bool archived}) {
    registeredMembers++;
    if (archived) archivedMembers++;
  }
}

/// One subscription receipt counted in the selected period, not a cash-fund
/// total or a second allocation. [receiptNumber] is the canonical identifier
/// used by PaymentReceiptService, which does not establish official issuance.
class CollectionOperation {
  final String recordId, districtName, institutionName, memberName;
  final String method, receiptNumber;
  final DateTime date;
  final bool estimated, archived;
  final int amount;

  const CollectionOperation({
    required this.recordId,
    required this.districtName,
    required this.institutionName,
    required this.memberName,
    required this.date,
    required this.estimated,
    required this.amount,
    required this.method,
    required this.receiptNumber,
    required this.archived,
  });

  String get dateLabel =>
      '${CollectionAnalysis.day(date)}${estimated ? ' (تبويب تقديري)' : ''}';
}

class CollectionPolicy {
  final int monthly;
  final Map<int, int> rates;
  final Map<String, Map<int, int>> booked;
  final Map<String, Map<int, int>> annual;
  const CollectionPolicy({
    required this.monthly,
    this.rates = const {},
    this.booked = const {},
    this.annual = const {},
  });

  factory CollectionPolicy.fromRows({
    required int monthly,
    required Iterable<dynamic> rates,
    required Iterable<dynamic> booked,
    Iterable<dynamic> annual = const [],
    required String memberKey,
  }) {
    final b = <String, Map<int, int>>{}, a = <String, Map<int, int>>{};
    for (final r in booked) {
      final id = r[memberKey]?.toString();
      if (id == null) continue;
      (b[id] ??= {}).addAll(readSubscriptionPeriodAmounts([r]));
    }
    for (final r in annual) {
      final id = r[memberKey]?.toString();
      if (id == null) continue;
      (a[id] ??= {}).addAll(readAnnualDues([r]));
    }
    return CollectionPolicy(
      monthly: monthly,
      rates: readSubscriptionPeriodAmounts(rates.toList()),
      booked: b,
      annual: a,
    );
  }
}

class CollectionAnalysis {
  static const firstReportYear = 2026;
  int get year => from.year;
  final DateTime from, through, capturedAt;
  final String source;
  final CollectionGroup total;
  final List<CollectionGroup> districts, institutions, months, debtYears;
  final List<CollectionOperation> operations;
  // The district representative receives deliberately aggregate-only data.
  final bool operationDetailsAvailable, populationComplete;
  final CollectionFollowups followups;
  final Set<String> districtSyncIds;
  final int unmatched,
      inconsistent,
      archivedReceipts,
      missingGeography,
      ledgerIssues;
  final bool cloudVerified;
  final String? accountId;
  final int pending;
  const CollectionAnalysis._({
    required this.from,
    required this.through,
    required this.capturedAt,
    required this.source,
    required this.total,
    required this.districts,
    required this.institutions,
    required this.months,
    required this.debtYears,
    required this.operations,
    required this.operationDetailsAvailable,
    required this.populationComplete,
    required this.followups,
    required this.districtSyncIds,
    required this.unmatched,
    required this.inconsistent,
    required this.archivedReceipts,
    required this.missingGeography,
    required this.ledgerIssues,
    required this.cloudVerified,
    required this.accountId,
    required this.pending,
  });

  int get archivedMembers => total.archivedMembers;
  int get archivedSubscription => total.archivedSubscription;

  /// MRU difference from the preceding month, only when both complete months
  /// are covered by the selected window; no misleading partial comparison.
  int? previousMonthChange(int index) {
    if (index <= 0 || index >= months.length) return null;
    final current = DateTime(from.year, from.month + index);
    final prior = DateTime(current.year, current.month - 1);
    final lastDay = DateTime(current.year, current.month + 1, 0);
    if (prior.isBefore(from) || lastDay.isAfter(through)) return null;
    return months[index].subscription - months[index - 1].subscription;
  }

  static String day(DateTime d) => d.toIso8601String().substring(0, 10);
  static String rate(double? x) =>
      x == null ? 'غير منطبق' : '${x.toStringAsFixed(1)}%';
  String get period => '${day(from)} إلى ${day(through)}';
  bool get sealEligible =>
      cloudVerified &&
      accountId != null &&
      pending == 0 &&
      districtSyncIds.isNotEmpty &&
      total.due > 0 &&
      unmatched == 0 &&
      inconsistent == 0 &&
      missingGeography == 0 &&
      total.undated == 0 &&
      ledgerIssues == 0;
  List<CollectionGroup> get ranked {
    final rows = institutions.where((g) => g.known && g.due > 0).toList();
    rows.sort((a, b) {
      // Compare exact rational rates; never compare rounded percentages.
      final byRate = (b.settled * a.due).compareTo(a.settled * b.due);
      if (byRate != 0) return byRate;
      final byBalance = a.remaining.compareTo(b.remaining);
      return byBalance != 0 ? byBalance : a.label.compareTo(b.label);
    });
    return rows;
  }

  List<CollectionGroup> get leastCash {
    final rows = institutions.where((g) => g.known && g.due > 0).toList();
    rows.sort((a, b) {
      final byAmount = a.subscription.compareTo(b.subscription);
      if (byAmount != 0) return byAmount;
      // Show the biggest exposure first when actual cash receipts tie.
      final byDue = b.due.compareTo(a.due);
      if (byDue != 0) return byDue;
      final byDebt = b.cumulativeDebt.compareTo(a.cumulativeDebt);
      return byDebt != 0 ? byDebt : a.label.compareTo(b.label);
    });
    return rows;
  }

  List<CollectionGroup> get zeroCash => leastCash.where((g) => g.subscription == 0).toList();
  List<CollectionGroup> get lowestCashTies {
    final ordered = leastCash;
    return ordered.isEmpty ? [] : ordered.where((g) => g.subscription == ordered.first.subscription).toList();
  }

  List<CollectionGroup> get debtPriority {
    final rows = institutions
        .where((g) => g.known && g.cumulativeDebt > 0)
        .toList();
    rows.sort((a, b) {
      final cmp = b.cumulativeDebt.compareTo(a.cumulativeDebt);
      return cmp != 0 ? cmp : a.label.compareTo(b.label);
    });
    return rows;
  }

  static String rateText(double? value) => value == null
      ? 'غير قابلة للاحتساب'
      : '${value.toStringAsFixed(1)} في المائة';

  List<String> get findings {
    final t = total;
    final cashTies = lowestCashTies;
    final zeros = zeroCash;
    final knownNoDue = institutions.where((g) => g.known && g.due == 0).length;
    final lines = <String>[
      'يتناول التقرير اشتراكات سنة $year وحدها، خلال الفترة $period، ويعرض وضعية الاستحقاقات والتسويات حتى تاريخ نهاية الفترة. مصدر الأرقام: $source.',
      'بلغ إجمالي الاشتراكات المقبوضة خلال الفترة ${t.subscription} أوقية جديدة. عدد عمليات الاشتراك المسجلة: ${t.receipts}. متوسط قيمة العملية: ${t.averageOperation?.toStringAsFixed(1) ?? 'غير منطبق'}${t.averageOperation == null ? '' : ' أوقية جديدة'}. استُبعدت رسوم البطاقات والمصاريف والعمليات التي لا تتضمن اشتراكاً.',
      if (t.due > 0)
        'بلغ إجمالي المستحقات في السنة المختارة ${t.due} أوقية جديدة، وسُوّي منها ${t.settled} أوقية جديدة، بنسبة ${rateText(t.collectionRate)}. وبلغ الرصيد المتبقي ${t.remaining} أوقية جديدة. بلغ عدد المنتسبين ذوي الاستحقاق ${t.eligible}. تسوية كاملة: ${t.fullyPaid}؛ تسوية جزئية: ${t.partiallyPaid}؛ دون تسوية: ${t.unpaid}. نسبة من سوّوا رصيدهم كلياً أو جزئياً: ${rateText(t.settlementParticipationRate)}.'
      else
        'لا توجد مستحقات قابلة للقياس في البيانات المتاحة، لذلك لا تُحتسب نسبة التحصيل ولا يُستنتج مستوى التزام المؤسسات من غياب الدفعات.',
      if (t.priorDebt == 0)
        'لا توجد ديون مستحقة عن سنوات سابقة لسنة التقرير منذ 2026، ولذلك يطابق الرصيد التراكمي المتبقي رصيد السنة المختارة؛ ويُعرضان في مؤشر موحّد بقيمة ${t.remaining} أوقية جديدة.'
      else
        'بلغ رصيد الديون المتراكمة منذ 2026 حتى نهاية الفترة ${t.cumulativeDebt} أوقية جديدة، موزعة على ${t.priorDebt} أوقية جديدة عن السنوات السابقة و${t.remaining} أوقية جديدة عن السنة المختارة. لا يشمل هذا الرصيد أي استحقاق قبل 2026.',
      if (ranked.isNotEmpty) ...[
        if (ranked.length == 1)
          'سجلت المؤسسة الوحيدة ذات المستحقات القابلة للمقارنة نسبة تسوية بلغت ${rateText(ranked.first.collectionRate)}. ولا توجد مؤسسة أخرى ذات مستحقات قابلة للمقارنة.'
        else if (ranked.first.settled * ranked.last.due ==
            ranked.last.settled * ranked.first.due)
          'تساوت نسب التسوية لدى جميع المؤسسات ذات المستحقات القابلة للمقارنة، وبلغت النسبة ${rateText(ranked.first.collectionRate)}.'
        else
          'بلغت أعلى نسبة تسوية ${rateText(ranked.first.collectionRate)}، وأدناها ${rateText(ranked.last.collectionRate)}. تعرض أسماء المؤسسات في جدول المؤشرات والترتيب المفصل.',
        'بلغ عدد المؤسسات ذات المستحقات ${ranked.length}. وبلغ عدد المؤسسات التي سوّت مستحقاتها بالكامل ${ranked.where((g) => g.remaining == 0).length}، بينما بلغ عدد المؤسسات التي لم تسجل أي تسوية ${ranked.where((g) => g.settled == 0).length}. ولا تُصنّف المؤسسات التي لا مستحقات عليها على أنها متأخرة.',
        if (zeros.isNotEmpty)
          'لم تسجل ${zeros.length} مؤسسة ذات استحقاق أي مقبوضات اشتراك خلال الفترة. أكبر استحقاق بينها ${zeros.first.due} أوقية جديدة، وترد المؤسسة في جدول المؤشرات؛ وتُرتب المؤسسات المتساوية في المقبوضات حسب حجم الاستحقاق ثم الدين التراكمي، لا أبجدياً.',
        if (cashTies.isNotEmpty && cashTies.first.subscription != 0)
          'أدنى قيمة للمقبوضات خلال الفترة ${cashTies.first.subscription} أوقية جديدة، اشتركت فيها ${cashTies.length} مؤسسة. أكبر استحقاق ضمن هذه المجموعة ${cashTies.first.due} أوقية جديدة وترد المؤسسة في جدول المؤشرات. لا تعادل قيمة المقبوضات وحدها نسبة التسوية.',
      ],
      'عدد المؤسسات المسجلة التي لا مستحقات عليها في السنة المختارة: $knownNoDue. تعرض في قائمة مستقلة ولا تدخل ترتيب الالتزام.',
      if (populationComplete)
        'المؤسسات بلا أي منتسب مسجل في بيانات الالتقاط: ${institutions.where((g) => g.known && g.registeredMembers == 0).length}. وتوضح القائمة أسباب غياب الاستحقاق المثبت بحسب وجود سجلات المنتسبين والدفتر المعتمد.',
    ];
    if (months.isNotEmpty && t.subscription > 0) {
      final peak = months.reduce((a, b) => a.subscription >= b.subscription ? a : b);
      final endMonths = months.where((g) => int.tryParse(g.name.split('/').last) != null && int.parse(g.name.split('/').last) >= 9).toList();
      final endCash = endMonths.fold<int>(0, (sum, g) => sum + g.subscription);
      lines.add('سُجل أعلى تحصيل شهري في ${peak.name} بمبلغ ${peak.subscription} أوقية جديدة.');
      if (endMonths.isNotEmpty) {
        lines.add('خلال الأشهر المشمولة من سبتمبر إلى ديسمبر بلغت المقبوضات ${endCash} أوقية جديدة، بنسبة ${rateText(endCash * 100 / t.subscription)} من مقبوضات الفترة المختارة.');
      }
    }
    final comparable = districts.where((d) => d.known && d.due > 0).toList()
      ..sort((a, b) => (b.settled * a.due).compareTo(a.settled * b.due));
    if (comparable.length > 1) {
      final best = comparable.first, low = comparable.last;
      final gap = best.collectionRate! - low.collectionRate!;
      lines.add(
        gap == 0
            ? 'تساوت نسب التسوية بين المقاطعات ذات المستحقات القابلة للمقارنة.'
            : 'تتفاوت نسب التسوية بين المقاطعات؛ سُجلت أعلى نسبة في ${best.name}، وبلغت ${rateText(best.collectionRate)}، وأدناها في ${low.name}، وبلغت ${rateText(low.collectionRate)}. ويصل الفارق إلى ${gap.toStringAsFixed(1)} نقطة مئوية، من دون أن تحدد هذه المقارنة أسباب التعثر.',
      );
    }
    if (t.allocatedCredit != 0) {
      lines.add(
        'بلغ صافي المبلغ المقبوض غير المخصص للاستحقاقات القائمة ${t.allocatedCredit} أوقية جديدة وفق دفتر الاشتراكات؛ ولا يُعد تسوية إضافية.',
      );
    }
    if (t.undated > 0 ||
        unmatched > 0 ||
        inconsistent > 0 ||
        missingGeography > 0) {
      lines.add(
        'جودة البيانات: عدد الدفعات دون تاريخ قبض فعلي: ${t.undated}؛ عدد العمليات غير المرتبطة بمنتسب: $unmatched؛ عدد العمليات التي لا يتطابق إجماليها مع مكوناتها: $inconsistent؛ عدد حالات الإسناد الجغرافي غير الصالح: $missingGeography. يلزم التحقق منها قبل اعتماد التقرير.',
      );
    }
    if (ledgerIssues > 0)
      lines.add(
        'بلغ عدد الحالات التي تحتاج إلى مراجعة ضمن الدفعات المؤثرة على الرصيد التراكمي $ledgerIssues.',
      );
    if (populationComplete) {
      lines.add(
        'عدد المنتسبين المؤرشفين وقت التقاط البيانات: ${t.archivedMembers}؛ عدد عمليات اشتراكاتهم في الفترة: ${t.archivedReceipts}؛ قيمة اشتراكاتهم المقبوضة المشمولة بالإجمالي: ${t.archivedSubscription} أوقية جديدة. ولا يدخل المؤرشفون في مقام نسبة التسوية.',
      );
    } else {
      lines.add('لا يتيح نطاق البيانات المتاح إحصاءً كاملاً للمؤرشفين والمقبوضات المرتبطة بهم أو للمؤسسات بلا منتسبين.');
    }
    return lines;
  }

  List<String> get recommendations => [
    if (debtPriority.isNotEmpty)
      'توجيه المتابعة أولاً إلى المؤسسات الأعلى رصيداً تراكمياً بحسب جدول الأولويات، ثم إعادة قياس التسوية بعد التحصيل.'
    else if (total.due > 0)
      'المحافظة على التسوية ومراجعة سجلات الاشتراكات والدفعات دورياً.'
    else
      'مراجعة اكتمال سجل المنتسبين والاستحقاقات قبل إصدار أحكام عن مستوى الالتزام.',
    if (zeroCash.isNotEmpty) 'مراجعة المؤسسات ذات الاستحقاق التي لم تسجل قبض اشتراكات في الفترة، والتحقق من التحويلات أو التسجيل المتأخر قبل اتخاذ إجراءات.',
    if (unmatched +
            inconsistent +
            missingGeography +
            total.undated +
            ledgerIssues >
        0)
      'تسوية العمليات غير المطابقة، وتصحيح تواريخ الدفع والإسناد الجغرافي من المستندات الأصلية قبل الختم.',
    'مقارنة الأداء بمؤشر التسوية النسبي لا بالمبالغ المطلقة وحدها، وتحديث التقرير بعد كل دورة تحصيل.',
  ];
  String get methodology =>
      'المنهجية: يشمل التقرير مكوّن الاشتراك الشهري لسنة التقرير فقط، ولا يشمل رسوم البطاقات أو المصاريف أو الدفعات الملغاة. تاريخ القبض هو التاريخ المسجل، وإلا يُستخدم آخر يوم من شهر/سنة الدفعة لأغراض التبويب فقط. الاستحقاق والتسوية تراكميان منذ بداية سنة التقرير وفق سياسة الأقساط ودفتر الاشتراكات المعتمدين، وتُربط المقبوضات بالسنة المستحقة دون تجاوز الاستحقاق. تُحتسب نسبة التسوية بقسمة مجموع المبالغ المسوّاة على مجموع المستحقات، ولا تُحسب بوصفها متوسط النسب الفردية. تُنسب العمليات إلى المؤسسة والمقاطعة المسجلتين حالياً؛ لا يُعاد بناء الانتقالات التاريخية. استحقاق الشهر يعكس سياسة الدفتر (بما فيها الفئات السنوية المعتمدة)، والتسوية الشهرية هي ما خُصص لذلك الشهر حتى تاريخ نهاية التقرير، لا ما قُبض فيه. تُحتسب الأشهر المشمولة كاملة وفق السياسة حتى لو بدأت الفترة المختارة في منتصف الشهر. تُقارن مقبوضات الشهر بسابقه فقط إذا شملت الفترة الشهرين كاملين. عند إتاحة كشف العمليات، يعرض رمز الوصل المطابق لمعرف الدفعة، دون إثبات أن الوصل قد أُصدر رسمياً؛ ويُظهر مكوّن الاشتراك ومصدر تاريخ التبويب. المؤرشفون خارج مقام النسبة، لكن المقبوضات المرتبطة بهم تظهر في إجمالي الدفعات. يوضح رصيد الديون أيضاً الاستحقاقات غير المسددة لكل سنة منذ 2026 مستقلة عن إيرادات السنة المختارة؛ وتُنسب التسوية إلى سنة الاستحقاق. لا تعني النتائج وجود علاقة سببية.';

  static CollectionAnalysis calculate({
    required DateTime from,
    required DateTime through,
    required List<Map<String, dynamic>> districtRows,
    required List<Map<String, dynamic>> institutionRows,
    required List<Map<String, dynamic>> memberRows,
    required List<Map<String, dynamic>> paymentRows,
    required CollectionPolicy policy,
    required String source,
    bool cloudVerified = false,
    String? accountId,
    int pending = 0,
    DateTime? capturedAt,
    bool operationDetailsAvailable = true,
    bool populationComplete = true,
    bool allowLocalReceiptKey = false,
    CollectionFollowups followups = const CollectionFollowups.unavailable(),
  }) {
    final start = calendarDay(from), end = calendarDay(through);
    if (start.year < firstReportYear || start.year != end.year)
      throw ArgumentError('يجب أن يكون التقرير ضمن سنة واحدة بدءاً من 2026.');
    if (end.isBefore(start)) throw ArgumentError('نهاية الفترة تسبق بدايتها.');
    final districts = <String, CollectionGroup>{};
    final institutions = <String, CollectionGroup>{};
    final geo = <String, String>{};
    final districtSyncIds = <String>{};
    final members = <String, Map<String, dynamic>>{};
    final operations = <CollectionOperation>[];
    bool boolValue(dynamic x) => x == true || x == 1;
    String? key(dynamic v) => v?.toString();
    final total = CollectionGroup('total', 'الإجمالي', '');
    final unknownDistrict = CollectionGroup(
      '',
      'مقاطعة غير محددة',
      '',
      known: false,
    );
    final unknownInstitution = CollectionGroup(
      '',
      'مؤسسة غير محددة',
      '',
      known: false,
    );
    final monthly = <int, CollectionGroup>{};
    final yearlyDebt = <int, CollectionGroup>{
      for (var y = firstReportYear; y <= end.year; y++)
        y: CollectionGroup('$y', '$y', ''),
    };
    CollectionGroup monthGroup(int year, int month) => monthly.putIfAbsent(
      periodKey(year, month),
      () => CollectionGroup(
        '$year-$month',
        '$year/${month.toString().padLeft(2, '0')}',
        '',
      ),
    );

    var missing = 0,
        unmatched = 0,
        inconsistent = 0,
        archivedReceipts = 0,
        ledgerIssues = 0;
    for (final d in districtRows) {
      final id = key(d['id']);
      if (id == null || districts.containsKey(id))
        throw StateError('معرّف مقاطعة غير صالح.');
      districts[id] = CollectionGroup(
        id,
        d['name']?.toString() ?? 'غير مسماة',
        '',
      );
      final sync = key(d['sync_uuid']);
      if (sync != null && sync.isNotEmpty) districtSyncIds.add(sync);
    }
    for (final i in institutionRows) {
      final id = key(i['id']);
      if (id == null || institutions.containsKey(id))
        throw StateError('معرّف مؤسسة غير صالح.');
      final districtId = key(i['district_id']);
      final district = districts[districtId];
      if (district == null)
        missing++;
      else
        geo[id] = district.id;
      institutions[id] = CollectionGroup(
        id,
        i['name']?.toString() ?? 'غير مسماة',
        district?.name ?? 'مقاطعة غير محددة',
        known: district != null,
      );
    }
    for (final m in memberRows) {
      final id = key(m['id']);
      if (id == null || members.containsKey(id))
        throw StateError('معرّف منتسب غير صالح.');
      members[id] = m;
      final archived = boolValue(m['is_archived']);
      // Count actual records, including records with inconsistent geography:
      // never label an institution empty if a raw member points at its ID.
      final registeredDistrict = districts[key(m['district_id'])] ?? unknownDistrict;
      final registeredInstitution = institutions[key(m['institution_id'])] ?? unknownInstitution;
      for (final g in [total, registeredDistrict, registeredInstitution]) {
        g.addRegisteredMember(archived: archived);
      }
    }
    (CollectionGroup, CollectionGroup) groupFor(Map<String, dynamic>? m) {
      final districtId = key(m?['district_id']),
          institutionId = key(m?['institution_id']);
      final district = districts[districtId];
      final institution = institutions[institutionId];
      if (district == null ||
          institution == null ||
          geo[institutionId] != districtId) {
        return (unknownDistrict, unknownInstitution);
      }
      return (district, institution);
    }

    final byYear = <String, Map<int, int>>{};
    final seen = <String>{};
    for (final r in paymentRows) {
      if (r['voided_at'] != null) continue;
      final paymentYear = (r['payment_year'] as num?)?.toInt();
      if (paymentYear == null ||
          paymentYear < firstReportYear ||
          paymentYear > end.year)
        continue;
      final id = key(r['id']);
      if (id == null || !seen.add(id))
        throw StateError('دفعة مكررة أو بدون معرّف.');
      final memberId = key(r['member_id']);
      final m = members[memberId];
      final p = SubscriptionPayment(
        paymentYear: (r['payment_year'] as num).toInt(),
        paymentMonth: (r['payment_month'] as num?)?.toInt(),
        paymentDate: r['payment_date']?.toString(),
        createdAt: r['created_at']?.toString() ?? '',
        subscriptionAmount: (r['subscription_amount'] as num?)?.toDouble() ?? 0,
        cardFee: (r['card_fee'] as num?)?.toDouble() ?? 0,
        totalAmount: (r['total_amount'] as num?)?.toDouble() ?? 0,
      );
      if (ledgerUnits(p.subscriptionAmount) == 0) continue;
      if (countsInSubscriptionLedger(p, end) &&
          (m == null ||
              DateTime.tryParse(p.paymentDate ?? '') == null ||
              ledgerUnits(p.totalAmount) !=
                  ledgerUnits(p.subscriptionAmount) + ledgerUnits(p.cardFee)))
        ledgerIssues++;
      if (m != null && countsInSubscriptionLedger(p, end)) {
        (byYear[memberId!] ??= {}).update(
          p.paymentYear,
          (n) => n + ledgerUnits(p.subscriptionAmount),
          ifAbsent: () => ledgerUnits(p.subscriptionAmount),
        );
      }
      if (paymentYear != start.year) continue;
      final date = paymentReportDate(p);
      if (date.isBefore(start) || date.isAfter(end)) continue;
      final estimated = DateTime.tryParse(p.paymentDate ?? '') == null;
      if (m == null) unmatched++;
      final archived = m != null && boolValue(m['is_archived']);
      if (archived) archivedReceipts++;
      if (ledgerUnits(p.totalAmount) !=
          ledgerUnits(p.subscriptionAmount) + ledgerUnits(p.cardFee))
        inconsistent++;
      final groups = groupFor(m);
      if (groups.$1 == unknownDistrict && m != null) missing++;
      final month = monthGroup(date.year, date.month);
      for (final g in [total, groups.$1, groups.$2, month]) {
        g.addPayment(p, estimated: estimated, archived: archived);
      }
      if (operationDetailsAvailable) {
        String? nonblank(dynamic x) {
          final value = x?.toString();
          return value == null || value.trim().isEmpty ? null : value;
        }
        final method = nonblank(r['payment_method']);
        final receiptKey = nonblank(r['sync_uuid'])?.trim() ??
            (allowLocalReceiptKey ? 'LOCAL-$id' : null);
        operations.add(CollectionOperation(
          recordId: id,
          districtName: groups.$1.name,
          institutionName: groups.$2.name,
          memberName: nonblank(m?['name']) ??
              nonblank(r['member_name']) ??
              'الاسم غير مسجل',
          date: date,
          estimated: estimated,
          amount: ledgerUnits(p.subscriptionAmount),
          method: method == null
              ? 'غير مسجلة'
              : method == 'banking_app'
                  ? 'تطبيق مصرفي'
                  : PaymentMethod.labelOf(method),
          receiptNumber: receiptKey ?? 'غير متاح',
          archived: archived,
        ));
      }
    }
    for (final entry in members.entries) {
      final m = entry.value;
      if (boolValue(m['is_archived'])) continue;
      final member = Member(
        districtId: 0,
        institutionId: 0,
        name: '',
        createdAt: m['created_at']?.toString() ?? '',
        updatedAt: '',
        joinedOn: m['joined_on']?.toString(),
        membershipStatus: m['membership_status']?.toString() ?? 'active',
        statusDate: m['status_date']?.toString(),
      );
      final groups = groupFor(m);
      if (groups.$1 == unknownDistrict) missing++;
      final fullLedger = SubscriptionLedger.calculate(
        member: member,
        asOf: end,
        rates: policy.rates,
        bookedDues: policy.booked[entry.key] ?? const {},
        annualDues: policy.annual[entry.key] ?? const {},
        allocations: const {},
        fallbackMonthlyRate: policy.monthly,
        received: 0,
        allocatedAcrossAllPeriods: 0,
        receiptsByYear: byYear[entry.key] ?? const {},
      );
      final ledger = SubscriptionLedger(
        months: fullLedger.months.where((m) => m.year == start.year).toList(),
        received: byYear[entry.key]?[start.year] ?? 0,
        unallocated:
            (byYear[entry.key]?[start.year] ?? 0) -
            fullLedger.months
                .where((m) => m.year == start.year)
                .fold<int>(0, (sum, m) => sum + m.allocated),
      );
      for (final line in fullLedger.months) {
        final debtYear = yearlyDebt[line.year];
        if (debtYear == null) continue;
        debtYear.due += line.amount;
        debtYear.settled += line.allocated;
      }
      // Monthly due attribution follows the existing ledger's period rates,
      // overrides and annual categories; cash is grouped by receipt date.
      for (final line in ledger.months) {
        final key = periodKey(line.year, line.month);
        if (key < periodKey(start.year, start.month) ||
            key > periodKey(end.year, end.month))
          continue;
        final month = monthGroup(line.year, line.month);
        month.due += line.amount;
        month.settled += line.allocated;
      }
      for (final g in [total, groups.$1, groups.$2]) {
        g.addLedger(ledger);
        g.addCumulative(fullLedger);
      }
    }
    final districtList = districts.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final institutionList = institutions.values.toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    if (unknownDistrict.receipts > 0 || unknownDistrict.members > 0 ||
        unknownDistrict.registeredMembers > 0)
      districtList.add(unknownDistrict);
    if (unknownInstitution.receipts > 0 || unknownInstitution.members > 0 ||
        unknownInstitution.registeredMembers > 0)
      institutionList.add(unknownInstitution);
    for (
      var month = DateTime(start.year, start.month);
      !month.isAfter(end);
      month = DateTime(month.year, month.month + 1)
    ) {
      monthly.putIfAbsent(
        periodKey(month.year, month.month),
        () => CollectionGroup(
          '${month.year}-${month.month}',
          '${month.year}/${month.month.toString().padLeft(2, '0')}',
          '',
        ),
      );
    }
    final monthKeys = monthly.keys.toList()..sort();
    operations.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate == 0 ? a.recordId.compareTo(b.recordId) : byDate;
    });
    return CollectionAnalysis._(
      from: start,
      through: end,
      capturedAt: capturedAt ?? DateTime.now(),
      source: source,
      total: total,
      districts: List.unmodifiable(districtList),
      institutions: List.unmodifiable(institutionList),
      months: List.unmodifiable(monthKeys.map((k) => monthly[k]!)),
      debtYears: List.unmodifiable(yearlyDebt.values),
      operations: List.unmodifiable(operations),
      operationDetailsAvailable: operationDetailsAvailable,
      populationComplete: populationComplete,
      followups: followups,
      districtSyncIds: Set.unmodifiable(districtSyncIds),
      unmatched: unmatched,
      inconsistent: inconsistent,
      archivedReceipts: archivedReceipts,
      missingGeography: missing,
      ledgerIssues: ledgerIssues,
      cloudVerified: cloudVerified,
      accountId: accountId,
      pending: pending,
    );
  }
}

