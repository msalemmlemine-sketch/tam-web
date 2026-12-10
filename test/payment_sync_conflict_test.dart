import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/cloud_service.dart';

void main() {
  test(
    'retry accepts equivalent business state across SQLite and PostgreSQL',
    () {
      expect(
        samePaymentBusinessState(
          {
            'direct_to_executive': 1,
            'total_amount': 200.0,
            'updated_at': 'client time',
          },
          {
            'direct_to_executive': true,
            'total_amount': 200,
            'payment_method': 'cash',
            'updated_at': 'server time',
          },
        ),
        isTrue,
      );
    },
  );

  test('changes to member, amount, date or reference are not equivalent', () {
    final previous = {
      'member_id': 'member-id',
      'total_amount': 200,
      'payment_year': 2026,
      'payment_date': '2026-04-01',
      'payment_reference': 'R1',
    };
    for (final change in {
      'member_id': 'different-id',
      'total_amount': 300,
      'payment_year': 2027,
      'payment_date': '2026-04-02',
      'payment_reference': 'R2',
    }.entries) {
      expect(
        samePaymentBusinessState(previous, {
          ...previous,
          change.key: change.value,
        }),
        isFalse,
        reason: change.key,
      );
    }
  });
}
