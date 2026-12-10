import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/repositories/subscription_repository.dart';
import 'package:tam_mobile/services/permission_service.dart';

import 'test_helper.dart';

void main() {
  test('payment search spans years, sorts latest, and excludes voided rows',
      () async {
    final temp = await openFreshTestDatabase();
    try {
      final r = SubscriptionRepository();
      Future<int> add(int year, String name, String ref) =>
          r.recordPayment(SubscriptionPayment(
            memberName: name,
            paymentReference: ref,
            paymentYear: year,
            paymentDate: '$year-02-01',
            subscriptionAmount: 100,
            totalAmount: 100,
            createdAt: '$year-02-01T08:00:00Z',
          ));
      final old = await add(2025, 'منتسب أول', 'TAM-OLD');
      final current = await add(2026, 'منتسب أول', 'TAM-2026%');
      final voided = await add(2027, 'منتسب أول', 'TAM-VOID');
      await r.voidPayment(voided, reason: 'test fixture');
      expect((await r.recentPayments()).map((p) => p.id), [current, old]);
      expect(
        (await r.searchPayments(query: 'منتسب', year: 2025)).single.id,
        old,
      );
      expect((await r.searchPayments(query: '%')).single.id, current);
      expect(await r.searchPayments(query: 'VOID'), isEmpty);
      PermissionService.currentUser = null;
      await expectLater(r.recentPayments(), throwsStateError);
    } finally {
      await closeTestDatabase(temp);
    }
  });
}
