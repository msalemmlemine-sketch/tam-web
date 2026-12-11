import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/institution.dart';
import 'package:tam_mobile/repositories/institution_repository.dart';
import 'package:tam_mobile/services/member_importer.dart';

import 'test_helper.dart';

void main() {
  late Directory dbDir;
  late int districtId;
  const timestamp = '2026-12-11T07:02:56.967Z';

  setUp(() async {
    dbDir = await openFreshTestDatabase();
    final db = await AppDatabase.instance.database;
    districtId = (await db.query('districts', limit: 1)).single['id'] as int;
  });

  tearDown(() async => closeTestDatabase(dbDir));

  test('new institution is saved and queued with its initial timestamp',
      () async {
    final repository = InstitutionRepository();
    final institutionId = await repository.create(Institution(
      districtId: districtId,
      name: 'إعدادية تجريبية',
      createdAt: timestamp,
    ));
    final db = await AppDatabase.instance.database;
    final row = (await db.query(
      'institutions',
      where: 'id = ?',
      whereArgs: [institutionId],
    ))
        .single;
    expect(row['created_at'], timestamp);
    expect(row['updated_at'], timestamp);
    expect(row['sync_uuid'], isNotEmpty);
    final event = (await db.query(
      'sync_outbox',
      where: 'table_name = ? AND local_row_id = ?',
      whereArgs: ['institutions', institutionId],
    ))
        .single;
    final payload = jsonDecode(event['payload_json'] as String);
    expect(payload['updated_at'], timestamp);
    expect(payload['sync_uuid'], row['sync_uuid']);
  });

  test('fresh database seeds institutions with both timestamps', () async {
    final db = await AppDatabase.instance.database;
    final rows = await db.query('institutions');
    expect(rows, isNotEmpty);
    expect(
        rows.every((row) =>
            row['updated_at'] == row['created_at'] &&
            row['updated_at'] is String),
        isTrue);
  });

  test('CSV import can create a previously unknown institution', () async {
    final input = Uint8List.fromList(utf8.encode(
      'name,district,institution\n'
      'عضو تجريبي,مقاطعة تجريبية,ثانوية تجريبية\n',
    ));
    final result = await MemberImporter().importBytes(input);
    expect(result.success, isTrue, reason: result.error);
    expect(result.added, 1);
    final db = await AppDatabase.instance.database;
    final row = (await db.query(
      'institutions',
      where: 'name = ?',
      whereArgs: ['ثانوية تجريبية'],
    ))
        .single;
    expect(row['updated_at'], row['created_at']);
    expect(row['sync_uuid'], isNotEmpty);
  });
}
