import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/district_collection.dart';

Map<String, dynamic> snapshot(String scope) => {
  'institution': 'مقاطعة الاختبار',
  'scope': scope,
  'as_of': '2026-02-28',
  'monthly_rate': 100,
  'rates': [],
  'members': [
    {
      'id': 'member-a',
      'name': 'اسم خاص لا يظهر في التقرير',
      'institution_name': 'مؤسسة أ',
      'membership_status': 'active',
      'booked_dues': [],
      'annual_dues': [],
      'payments': [
        {
          'payment_year': 2026,
          'payment_month': 1,
          'payment_date': '2026-01-01',
          'created_at': '2026-01-01',
          'subscription_amount': 100,
          'card_fee': 20,
          'total_amount': 120,
        },
      ],
    },
    {
      'id': 'member-b',
      'name': 'اسم خاص آخر',
      'institution_name': 'مؤسسة ب',
      'membership_status': 'active',
      'booked_dues': [],
      'annual_dues': [],
      'payments': [],
    },
  ],
};
void main() {
  test(
    'district-only aggregate, no individual names, no seals and no other scope',
    () {
      final report = districtCollectionFromSnapshot(snapshot('district'), 2026);
      expect(report.total.subscription, 100);
      expect(report.total.due, 400);
      expect(report.total.cumulativeDebt, 300);
      expect(report.ranked.map((g) => g.name), ['مؤسسة أ', 'مؤسسة ب']);
      expect(report.districts.single.name, 'مقاطعة الاختبار');
      expect(report.findings.join(' '), isNot(contains('اسم خاص')));
      expect(report.sealEligible, false);
      expect(
        () => districtCollectionFromSnapshot(snapshot('institution'), 2026),
        throwsStateError,
      );
      expect(
        () => districtCollectionFromSnapshot(snapshot('district'), 2027),
        throwsStateError,
      );
    },
  );
}
