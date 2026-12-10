import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/district.dart';
import 'package:tam_mobile/repositories/district_repository.dart';
import 'package:tam_mobile/services/backup_service.dart';

import 'test_helper.dart';

void main() {
  late Directory tempDir;
  final districtRepo = DistrictRepository();
  final backupService = BackupService();

  setUp(() async {
    tempDir = await openFreshTestDatabase();
  });

  tearDown(() async {
    await closeTestDatabase(tempDir);
  });

  test('يتعرف على نسخة SQLite القديمة', () async {
    await districtRepo.create(District(
        name: 'مقاطعة قبل النسخ', createdAt: DateTime.now().toIso8601String()));

    final db = await AppDatabase.instance.database;
    final file = "${tempDir.path}/legacy.db";
    await db.execute("VACUUM INTO ?", [file]);
    final isValid = await backupService.isValidSqliteFile(file);
    expect(isValid, isTrue);
  });

  test('isValidSqliteFile يرفض ملفًا عاديًا ليس قاعدة بيانات', () async {
    final fakeFile = File('${tempDir.path}/fake.db');
    await fakeFile.writeAsString('هذا ليس ملف قاعدة بيانات');
    final isValid = await backupService.isValidSqliteFile(fakeFile.path);
    expect(isValid, isFalse);
  });

  test('restoreBackup يستبدل البيانات الحالية فعليًا ببيانات النسخة المستعادة',
      () async {
    final baseline = (await districtRepo.getAll()).length;
    await districtRepo.create(District(
        name: 'بيانات قديمة قبل النسخ',
        createdAt: DateTime.now().toIso8601String()));
    final db = await AppDatabase.instance.database;
    final backupBeforeChange = "${tempDir.path}/legacy.db";
    await db.execute("VACUUM INTO ?", [backupBeforeChange]);

    // نغيّر البيانات الحالية بعد أخذ النسخة — لنتأكد أن الاستعادة
    // تعيدها فعليًا للحالة القديمة، لا مجرد نجاح شكلي.
    await districtRepo.create(District(
        name: 'بيانات جديدة بعد النسخ',
        createdAt: DateTime.now().toIso8601String()));
    expect((await districtRepo.getAll()).length, baseline + 2);

    final restoreResult = await backupService.restoreBackup(backupBeforeChange);
    expect(restoreResult.success, isTrue);

    final districtsAfterRestore = await districtRepo.getAll();
    expect(districtsAfterRestore.length, baseline + 1);
    expect(districtsAfterRestore.map((d) => d.name),
        contains('بيانات قديمة قبل النسخ'));
    expect(districtsAfterRestore.map((d) => d.name),
        isNot(contains('بيانات جديدة بعد النسخ')));
  });

  test('restoreBackup يرفض ملفًا غير صالح ولا يمس البيانات الحالية إطلاقًا',
      () async {
    final baseline = (await districtRepo.getAll()).length;
    await districtRepo.create(District(
        name: 'بيانات يجب ألا تتأثر',
        createdAt: DateTime.now().toIso8601String()));

    final fakeFile = File('${tempDir.path}/invalid.db');
    await fakeFile.writeAsString('ليس sqlite');

    final result = await backupService.restoreBackup(fakeFile.path);
    expect(result.success, isFalse);

    final districts = await districtRepo.getAll();
    expect(districts.length, baseline + 1);
    expect(districts.map((d) => d.name), contains('بيانات يجب ألا تتأثر'));
  });
  test(
      'encrypted export restores, but wrong password and tampering are non-destructive',
      () async {
    const password = 'long test passphrase';
    await districtRepo.create(
        District(name: 'before', createdAt: DateTime.now().toIso8601String()));
    final backup = await backupService.createBackup(password: password);
    expect(backup.success, isTrue, reason: backup.error);
    expect(await backupService.isEncrypted(backup.filePath!), isTrue);
    expect(await backupService.isValidSqliteFile(backup.filePath!), isFalse);
    await districtRepo.create(
        District(name: 'after', createdAt: DateTime.now().toIso8601String()));
    expect(
        (await backupService.restoreBackup(backup.filePath!, password: 'wrong'))
            .success,
        isFalse);
    final data = await File(backup.filePath!).readAsBytes();
    data[data.length - 1] ^= 1;
    final damaged =
        await File('${tempDir.path}/damaged.tambak').writeAsBytes(data);
    expect(
        (await backupService.restoreBackup(damaged.path, password: password))
            .success,
        isFalse);
    expect((await districtRepo.getAll()).map((d) => d.name), contains('after'));
    final restore =
        await backupService.restoreBackup(backup.filePath!, password: password);
    expect(restore.success, isTrue, reason: restore.error);
    expect((await districtRepo.getAll()).map((d) => d.name),
        isNot(contains('after')));
  });
}
