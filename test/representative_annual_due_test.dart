import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/representative_analysis.dart';
import 'package:tam_mobile/services/representative_overview.dart';

Map<String, dynamic> pay(int year, String date, int sum) => {
  'payment_year': year,
  'payment_date': date,
  'subscription_amount': sum,
};

Map<String, dynamic> row(
  String name,
  String school,
  List payments, {
  bool annual = false,
  String? joined,
}) => {
  'name': name,
  'institution_name': school,
  'membership_status': 'active',
  'joined_on': joined,
  'payments': payments,
  'annual_dues': annual
      ? [
          {'due_year': 2026, 'amount': 2400},
        ]
      : [],
};

RepresentativeOverview overview(String date, List members) =>
    RepresentativeOverview.fromJson({
      'scope': 'district',
      'institution': 'fixture',
      'as_of': date,
      'monthly_rate': 100,
      'members': members,
    });

void main() {
  test('ranking uses authorized annual assignments, not receipt amounts', () {
    final s = overview('2026-12-10', [
      row('A', 'Annual', [pay(2026, '2026-11-03', 1200)], annual: true),
      row('B', 'Regular', [pay(2026, '2026-11-03', 900)]),
    ]);
    final a = RepresentativeAnalysis.fromSnapshot(s);
    expect(a.institutions.first.label, 'Annual');
    expect(a.institutions.first.due, 2400);
    expect(a.institutions.first.remaining, 1200);
    expect(a.institutions.first.coverage, .5);
    expect(a.institutions.last.coverage, .75);
  });

  test('late join, archived payment and year-specific clearance', () {
    final payments = [
      pay(2025, '2025-11-01', 600),
      pay(2026, '2027-01-02', 2400),
    ];
    final late = row(
      'A',
      'Annual',
      payments,
      annual: true,
      joined: '2026-10-14',
    );
    expect(overview('2026-10-31', [late]).members.single.due, 0);
    expect(overview('2026-11-01', [late]).members.single.remaining, 2400);
    final m = overview('2027-01-05', [late]).members.single;
    expect(m.due, 2500);
    expect(m.paid, 2400);
    expect(m.remaining, 100);
    expect(m.payments.single.year, 2026);
  });
}
