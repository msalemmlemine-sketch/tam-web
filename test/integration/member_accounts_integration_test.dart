import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/repositories/member_repository.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/auth_service.dart';
import 'package:tam_mobile/services/member_importer.dart';
import 'package:tam_mobile/services/permission_service.dart';
import 'package:tam_mobile/services/secure_kv_store.dart';

import 'test_helper.dart';

void main() {
  late Directory workspace;
  final users = UserRepository();

  setUp(() async {
    workspace = await openFreshTestDatabase();
  });

  tearDown(() async {
    await closeTestDatabase(workspace);
  });

  Future<Member> member(String name, {String? guide, String? phone}) async {
    final db = await AppDatabase.instance.database;
    const created = '2026-01-01T00:00:00Z';
    final district = await db.query('districts',
        where: 'name = ?', whereArgs: ['اختبار الحسابات'], limit: 1);
    final did = district.isEmpty
        ? await db.insert('districts', {
            'name': 'اختبار الحسابات',
            'created_at': created,
            'updated_at': created,
          })
        : district.single['id'] as int;
    final institutions = await db.query('institutions',
        where: 'district_id = ?', whereArgs: [did], limit: 1);
    final institutionId = institutions.isEmpty
        ? await db.insert('institutions', {
            'district_id': did,
            'name': 'مدرسة الاختبار',
            'created_at': created,
            'updated_at': created,
          })
        : institutions.single['id'] as int;
    return Member(
      name: name,
      districtId: did,
      institutionId: institutionId,
      guide: guide,
      phone: phone,
      createdAt: '2026-01-01T00:00:00Z',
      updatedAt: '2026-01-01T00:00:00Z',
    );
  }

  test(
    'new members get one least-privilege account without a phone password',
    () async {
      final repo = MemberRepository();
      final id = await repo.create(
        await member('منتسب أول', guide: 'Guide1', phone: '+22212345678'),
      );
      final noGuideId = await repo.create(await member('منتسب دون دليل'));
      final collision = await repo.create(
        await member('دليل مكرر', guide: 'guide1'),
      );
      final user = (await users.getByMemberId(id))!;
      expect(user.role, AppRole.member);
      expect(user.username, 'guide1');
      expect(user.mustChangePassword, isTrue);
      expect(await users.verifyLocalPassword(user, '+22212345678'), isFalse);
      expect(await users.getByMemberId(noGuideId), isNotNull);
      expect(
        (await users.getByMemberId(collision))!.username,
        isNot(user.username),
      );
      await users.setActive(user.id, false);
      await users.updateRole(user.id, AppRole.financeSecretary);
      await users.ensureMemberAccount(
        memberId: id,
        displayName: 'اسم محدث',
        guide: 'changed',
      );
      final existing = (await users.getByMemberId(id))!;
      expect(existing.id, user.id);
      expect(existing.role, AppRole.financeSecretary);
      expect(existing.isActive, isFalse);
      expect(existing.passwordHash, user.passwordHash);
    },
  );

  test(
      'CSV import creates one account even without a phone and does not duplicate on retry',
      () async {
    final csv = File('${workspace.path}/members.csv');
    await csv.writeAsString(
      'الاسم,المقاطعة,المؤسسة,الدليل المالي\nاختبار الاستيراد,مقاطعة اختبار,مؤسسة اختبار,042199\n',
    );
    final result = await MemberImporter().importFile(csv.path);
    expect(result.success, isTrue, reason: result.error);
    expect(result.added, 1);
    final imported = (await users.getByUsername('042199'))!;
    expect(imported.role, AppRole.member);
    expect(imported.memberId, isNotNull);
    final retry = await MemberImporter().importFile(csv.path);
    expect(retry.skipped, 1);
    expect((await users.getByUsername('042199'))!.id, imported.id);
  });

  test(
    'last admin protected and suspended local session is no longer authorized',
    () async {
      final admin = (await users.getByUsername('admin'))!;
      await expectLater(users.setActive(admin.id, false), throwsStateError);
      await expectLater(
        users.updateRole(admin.id, AppRole.financeSecretary),
        throwsStateError,
      );
      final id = await MemberRepository().create(
        await member('منتسب معلّق', guide: 'pending'),
      );
      final memberAccount = (await users.getByMemberId(id))!;
      await users.issueLocalTemporaryPassword(
        memberAccount.id,
        'Fixture-Password-27',
      );
      final auth = AuthService(storage: InMemorySecureKvStore());
      final result = await auth.login(
        memberAccount.username,
        'Fixture-Password-27',
      );
      expect(result.result, LoginResult.mustChangePassword);
      expect(PermissionService.can(Permission.viewReports), isFalse);
      await expectLater(
          users.setActive(memberAccount.id, false), throwsStateError);
      PermissionService.currentUser = admin;
      await users.setActive(memberAccount.id, false);
      expect(await auth.currentUser(), isNull);
      expect(PermissionService.can(Permission.viewReports), isFalse);
    },
  );

  test('missing and unrecognized roles do not grant staff permissions', () {
    PermissionService.currentUser = null;
    expect(PermissionService.can(Permission.manageMembers), isFalse);
    expect(
      RolePermissions.can(
        AppRoleX.fromKey('unexpected'),
        Permission.manageMembers,
      ),
      isFalse,
    );
  });
}
