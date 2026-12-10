import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/representative_overview.dart';

void main() {
  test(
      'school snapshot excludes archives, honors joined month and scoped years',
      () {
    final result = RepresentativeOverview.fromJson({
      'institution': 'ثانوية الاختبار',
      'scope': 'institution',
      'as_of': '2027-01-20',
      'monthly_rate': 100,
      'members': [
        {
          'name': 'منتسب تجريبي',
          'joined_on': '2026-10-02',
          'membership_status': 'active',
          'payments': [
            {'payment_year': 2023, 'subscription_amount': 400},
            {
              'payment_year': 2026,
              'subscription_amount': 100,
              'payment_date': '2027-01-05'
            },
            {'payment_year': 2027, 'subscription_amount': 300},
            {
              'payment_year': 2027,
              'subscription_amount': 800,
              'payment_date': '2027-02-01'
            },
          ],
        }
      ],
    });
    expect(result.name, 'ثانوية الاختبار');
    final row = result.members.single;
    expect(row.due, 300);
    expect(row.paid, 400);
    expect(row.remaining, 100);
    expect(row.payments.map((p) => p.year), [2026, 2027]);
  });
  test('an unknown scope cannot be displayed', () {
    expect(
        () => RepresentativeOverview.fromJson({
              'institution': 'اختبار',
              'scope': 'other',
              'as_of': '2026-12-10',
              'monthly_rate': 100,
              'members': [],
            }),
        throwsFormatException);
  });
}
