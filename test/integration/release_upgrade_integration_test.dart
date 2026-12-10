import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'test_helper.dart';

void main() {
  test('schema 14 to 17 retains existing receipt amounts and local data',
      () async {
    final temporary = await openFreshTestDatabase();
    try {
      final db = await AppDatabase.instance.database;
      final settings = await db.query('subscription_settings');
      final id = await db.insert('subscription_payments', {
        'sync_uuid': 'prior-payment-fixture',
        'payment_year': 2026,
        'subscription_amount': 200,
        'card_fee': 30,
        'total_amount': 230,
        'created_at': '2026-10-04T08:00:00Z',
      });
      // Simulate the previous release schema without rewriting other tables.
      await db
          .execute('ALTER TABLE subscription_payments DROP COLUMN void_reason');
      await db
          .execute('ALTER TABLE subscription_payments DROP COLUMN voided_at');
      await db.execute('ALTER TABLE members DROP COLUMN joined_on');
      await db.execute('DROP TABLE payment_receipt_snapshots');
      await db.execute('PRAGMA user_version = 14');
      await AppDatabase.instance.close();

      final upgraded = await AppDatabase.instance.database;
      final row = (await upgraded
              .query('subscription_payments', where: 'id=?', whereArgs: [id]))
          .single;
      expect(
          (await upgraded.rawQuery('PRAGMA user_version')).single.values.single,
          17);
      expect(row['sync_uuid'], 'prior-payment-fixture');
      expect(row['total_amount'], 230);
      expect(row['subscription_amount'], 200);
      expect(row['card_fee'], 30);
      expect(row.containsKey('voided_at'), isTrue);
      expect(row['voided_at'], isNull);
      expect(await upgraded.query('subscription_settings'), settings);
      expect(await upgraded.query('payment_receipt_snapshots'), isEmpty);
    } finally {
      await closeTestDatabase(temporary);
    }
  });
}
