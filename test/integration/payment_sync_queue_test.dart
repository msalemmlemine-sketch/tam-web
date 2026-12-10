import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/subscription_payment.dart';
import 'package:tam_mobile/repositories/subscription_repository.dart';
import 'package:tam_mobile/services/sync_outbox.dart';

import 'test_helper.dart';

void main() {
  late Directory directory;
  setUp(() async => directory = await openFreshTestDatabase());
  tearDown(() async => closeTestDatabase(directory));

  test('queued correction carries the prior financial amount and stable UUID',
      () async {
    final repository = SubscriptionRepository();
    final now = DateTime.now().toUtc().toIso8601String();
    SubscriptionPayment payment(double amount, [int? id]) =>
        SubscriptionPayment(id: id, paymentYear: 2026,
            memberName: 'Test member', subscriptionAmount: amount,
            createdAt: now);
    final id = await repository.recordPayment(payment(100));
    await repository.updatePayment(payment(200, id));
    final entries = (await const SyncOutbox().pending())
        .where((row) => row['table_name'] == 'subscription_payments')
        .map((row) => jsonDecode(row['payload_json'] as String) as Map)
        .toList();
    expect(entries, hasLength(2));
    expect(entries[0]['sync_uuid'], isNotEmpty);
    expect(entries[1]['sync_uuid'], entries[0]['sync_uuid']);
    expect(entries[1]['subscription_amount'], 200);
    expect(entries[1]['_payment_base']['subscription_amount'], 100);
  });
}
