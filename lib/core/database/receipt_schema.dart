import 'package:sqflite/sqflite.dart';

Future<void> createReceiptSchema(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS payment_receipt_snapshots (
      payment_key TEXT PRIMARY KEY,
      issued_at TEXT NOT NULL,
      remaining_debt INTEGER,
      member_name TEXT NOT NULL,
      confirmed INTEGER NOT NULL DEFAULT 0
    )
  ''');
}
