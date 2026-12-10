import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/repositories/member_repository.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/auth_service.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/secure_kv_store.dart';

import 'test_helper.dart';

void main() {
  late Directory temp;
  late AuthService auth;

  setUp(() async {
    temp = await openFreshTestDatabase();
    auth = AuthService(storage: InMemorySecureKvStore());
  });

  tearDown(() async {
    PermissionService.currentUser = null;
    await closeTestDatabase(temp);
  });

  test('fresh web database does not seed default accounts', () async {
    final db = await AppDatabase.instance.database;
    expect(await db.query('users'), isEmpty);
  });

  test('an old local privileged account cannot authenticate without Supabase',
      () async {
    const password = 'synthetic-test-secret-not-a-default';
    final users = UserRepository();
    final account = await users.createLocalUser(
      username: 'legacy-fixture',
      password: password,
      displayName: 'مدير افتراضي للاختبار',
      role: AppRole.administrator,
    );
    expect(await users.verifyLocalPassword(account, password), isTrue);
    final outcome = await auth.login(account.username, password);
    expect(outcome.result, LoginResult.unavailable);
    expect(outcome.user, isNull);
    expect(await auth.hasActiveSession(), isFalse);
    expect(await auth.currentUser(), isNull);
  });

  test('adding a member stores the contact number without creating an account',
      () async {
    PermissionService.currentUser = const AppUser(
        id: 1,
        username: 'fixture',
        displayName: 'مدير اختبار',
        passwordHash: '',
        passwordSalt: '',
        role: AppRole.administrator,
        failedAttempts: 0,
        mustChangePassword: false);
    final db = await AppDatabase.instance.database;
    final now = DateTime.now().toIso8601String();
    final district = await db.insert(
        'districts', {'name': 'مقاطعة اختبار الأمان', 'created_at': now});
    final school = await db.insert('institutions', {
      'name': 'مؤسسة اختبار الأمان',
      'district_id': district,
      'created_at': now,
      'updated_at': now
    });
    final repo = MemberRepository();
    final id = await repo.create(Member(
        districtId: district,
        institutionId: school,
        name: 'منتسب اختباري',
        guide: 'FIXTURE',
        phone: '00000000',
        createdAt: now,
        updatedAt: now));
    expect((await repo.getById(id))?.phone, '00000000');
    expect(await db.query('users'), isEmpty);
    expect(
        await db.query('sync_outbox',
            where: 'table_name = ?', whereArgs: ['members']),
        hasLength(1));
  });
}
