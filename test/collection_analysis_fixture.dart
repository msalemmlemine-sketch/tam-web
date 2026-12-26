import 'package:tam_mobile/services/payment_analysis.dart';

List<Map<String, dynamic>> districts = [
  {'id': 'd1', 'sync_uuid': 'uid1', 'name': 'المقاطعة الأولى'},
  {'id': 'd2', 'sync_uuid': 'uid2', 'name': 'المقاطعة الثانية'},
  {'id': 'd3', 'sync_uuid': 'uid3', 'name': 'مقاطعة بلا دفعات'},
];
List<Map<String, dynamic>> institutions = [
  {'id': 'i1', 'district_id': 'd1', 'name': 'المؤسسة الصغيرة'},
  {'id': 'i2', 'district_id': 'd1', 'name': 'المؤسسة الكبيرة'},
  {'id': 'i3', 'district_id': 'd2', 'name': 'المؤسسة دون دفع'},
  {'id': 'i4', 'district_id': 'd3', 'name': 'مؤسسة بلا منتسبين'},
];
Map<String, dynamic> member(
  String id,
  String district,
  String institution, {
  bool archived = false,
}) => {
  'id': id,
  'district_id': district,
  'institution_id': institution,
  'is_archived': archived,
  'membership_status': 'active',
  'created_at': '2026-01-01',
};
List<Map<String, dynamic>> members = [
  member('m1', 'd1', 'i1'),
  member('m2', 'd1', 'i2'),
  member('m3', 'd1', 'i2'),
  member('m4', 'd2', 'i3'),
  member('m5', 'd2', 'i3', archived: true),
];
Map<String, dynamic> pay(
  String id,
  String? person,
  int amount,
  String? date, {
  int card = 0,
  String? voided,
  int? month,
}) => {
  'id': id,
  'member_id': person,
  'payment_year': 2026,
  'payment_month': month,
  'payment_date': date,
  'created_at': '2026-02-02',
  'subscription_amount': amount,
  'card_fee': card,
  'total_amount': amount + card,
  'voided_at': voided,
};

List<Map<String, dynamic>> payments = [
  pay('p1', 'm1', 200, '2026-02-01', card: 25),
  pay('p2', 'm2', 300, '2026-01-04'),
  pay('p3', 'm3', 50, '2026-02-04'),
  pay('p4', 'm4', 0, '2026-02-05', card: 500),
  pay('p5', 'm4', 200, '2026-02-01', voided: '2026-02-02'),
  pay('p6', 'm3', 100, '2026-03-01'),
  {...pay('prior', 'm3', 999, '2026-02-02'), 'payment_year': 2025},
];
CollectionAnalysis fixture({
  List<Map<String, dynamic>>? rows,
  DateTime? from,
  DateTime? through,
  CollectionPolicy? policy,
  bool cloud = false,
  int pending = 0,
}) => CollectionAnalysis.calculate(
  from: from ?? DateTime(2026, 2),
  through: through ?? DateTime(2026, 2, 28),
  districtRows: districts,
  institutionRows: institutions,
  memberRows: members,
  paymentRows: rows ?? payments,
  policy: policy ?? const CollectionPolicy(monthly: 100),
  source: 'بيانات اختبارية',
  cloudVerified: cloud,
  accountId: cloud ? 'account' : null,
  pending: pending,
);
void check(bool value, String label) {
  if (!value) throw StateError(label);
}

void verifyFixture() {
  final annualSnapshot = fixture(
    from: DateTime(2026),
    through: DateTime(2026, 12, 26),
  );
  check(
    annualSnapshot.total.subscription == 650 &&
        annualSnapshot.total.due == 4800 &&
        annualSnapshot.months.length == 12,
    'full 2026, zero-payment months and no old-year contamination',
  );
  final nextYear = fixture(
    from: DateTime(2027),
    through: DateTime(2027, 2, 28),
    rows: [
      ...payments,
      {...pay('newyear', 'm1', 100, '2027-01-10'), 'payment_year': 2027},
      pay('lateprior', 'm1', 800, '2027-02-05'),
    ],
  );
  check(
    nextYear.total.due == 800 &&
        nextYear.total.settled == 100 &&
        nextYear.total.subscription == 100 &&
        nextYear.months.length == 2,
    'future year isolated from earlier year dues and cash',
  );
  check(
    nextYear.total.cumulativeDue == 5600 &&
        nextYear.total.cumulativeSettled == 1550 &&
        nextYear.total.cumulativeDebt == 4050 &&
        nextYear.total.priorDebt == 3350 &&
        nextYear.debtYears.length == 2,
    'prior-year debt including late receipts is reported separately since 2026',
  );

  var rejected = false;
  try {
    fixture(from: DateTime(2025, 12));
  } on ArgumentError {
    rejected = true;
  }
  check(rejected, 'before baseline or mixed years rejected');
  final a = fixture(), t = a.total;
  check(
    t.subscription == 250 && t.receipts == 2,
    'period subscription excludes card-only, void, earlier/future cash',
  );
  check(
    t.due == 800 && t.settled == 450 && t.remaining == 350,
    'cumulative ledger and overpayment cap',
  );
  check(
    t.eligible == 4 && t.fullyPaid == 2,
    'archived excluded from denominator',
  );
  check(
    a.ranked.map((g) => g.id).join(',') == 'i1,i2,i3',
    'commitment ranked by denominator, zero-paying included',
  );
  check(
    a.leastCash.first.id == 'i3' && a.leastCash.last.id == 'i1',
    'least actual subscription',
  );
  check(
    a.institutions.singleWhere((g) => g.id == 'i4').collectionRate == null,
    'no dues is not zero percent',
  );
  check(
    a.districts.fold<int>(0, (s, g) => s + g.due) == t.due,
    'district dues reconcile',
  );
  check(
    a.districts.fold<int>(0, (s, g) => s + g.subscription) == t.subscription,
    'district cash reconciles',
  );
  check(
    a.months.single.due == 400 && a.months.single.settled == 200,
    'February due, allocated through period end',
  );
  check(
    a.months.single.subscription == 250,
    'month collection differs from allocation',
  );
  check(
    a.findings.join(' ').contains('56.3 في المائة'),
    'narrative directly uses calculated rate',
  );
  check(
    !a.sealEligible &&
        fixture(cloud: true).sealEligible &&
        !fixture(cloud: true, pending: 1).sealEligible,
    'draft and pending seal guard',
  );
  final anomalies = fixture(
    cloud: true,
    rows: [
      ...payments,
      pay('p7', null, 20, '2026-02-05'),
      pay('p8', 'm3', 10, null, month: 2),
    ],
  );
  check(
    anomalies.total.subscription == 280 &&
        anomalies.unmatched == 1 &&
        anomalies.total.undated == 1,
    'unmatched and estimated date visible',
  );
  check(
    !anomalies.sealEligible && anomalies.ledgerIssues == 2,
    'anomalies cannot receive seals',
  );
  check(
    anomalies.districts.fold<int>(0, (s, g) => s + g.subscription) == 280,
    'unmatched bucket reconciles',
  );
  final annual = fixture(
    policy: const CollectionPolicy(
      monthly: 100,
      annual: {
        'm1': {2026: 1200},
      },
    ),
  );
  check(
    annual.total.due == 1800 && annual.total.settled == 450,
    'approved annual override retained',
  );
  final zero = fixture(rows: [], policy: const CollectionPolicy(monthly: 0));
  check(
    zero.total.due == 0 &&
        zero.ranked.isEmpty &&
        zero.total.collectionRate == null &&
        !zero.sealEligible,
    'empty denominator not a ranking',
  );
}
