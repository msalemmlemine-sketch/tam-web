import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/institution_rep_service.dart';

void main() {
  test('Institution snapshot respects enrollment, archived years, and prior year allocation', () {
    Map<String, dynamic> payment(int year, int amount, String date) => {
      'payment_year': year,
      'payment_date': date,
      'created_at': date,
      'subscription_amount': amount,
      'card_fee': 0,
      'total_amount': amount,
    };
    final data = InstitutionRepSnapshot.fromJson({
      'institution': 'Test school',
      'as_of': '2027-01-05',
      'monthly_rate': 100,
      'members': [
        {
          'name': 'Legacy',
          'membership_status': 'active',
          'joined_on': null,
          'payments': [
            payment(2025, 500, '2025-12-01'),
            payment(2026, 400, '2026-12-01'),
          ],
        },
        {
          'name': 'New',
          'membership_status': 'active',
          'joined_on': '2026-10-14',
          'payments': [
            payment(2026, 100, '2026-12-01'),
            payment(2026, 50, '2027-01-02'),
          ],
        },
      ],
    });
    final old = data.members.first;
    expect(old.ledger.due, 1300);
    expect(old.ledger.received, 400);
    expect(old.ledger.remaining, 900);
    expect(old.payments.length, 1);
    final late = data.members.last;
    expect(late.ledger.due, 300);
    expect(late.ledger.remaining, 150);
    expect(
      late.ledger.months
          .where((m) => m.year == 2026)
          .fold<int>(0, (n, m) => n + m.remaining),
      50,
    );
  });
  test(
    'Snapshot applies explicit period rates and member dues before fallback',
    () {
      final snapshot = InstitutionRepSnapshot.fromJson({
        'institution': 'A',
        'as_of': '2026-03-14',
        'monthly_rate': 120,
        'rates': [
          {'due_year': 2026, 'due_month': 2, 'amount': 175},
        ],
        'members': [
          {
            'name': 'Legacy',
            'membership_status': 'active',
            'payments': [],
            'booked_dues': [
              {'due_year': 2026, 'due_month': 2, 'amount': 240},
            ],
          },
          {'name': 'Regular', 'membership_status': 'active', 'payments': []},
        ],
      });
      expect(snapshot.members.first.ledger.remaining, 480);
      expect(snapshot.members.last.ledger.remaining, 415);
    },
  );
}
