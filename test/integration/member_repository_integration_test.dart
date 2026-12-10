import 'dart:io';
import 'dart:convert';

import 'package:tam_mobile/core/database/app_database.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/services/permission_service.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/district.dart';
import 'package:tam_mobile/models/institution.dart';
import 'package:tam_mobile/models/member.dart';
import 'package:tam_mobile/repositories/district_repository.dart';
import 'package:tam_mobile/repositories/institution_repository.dart';
import 'package:tam_mobile/repositories/member_repository.dart';

import 'test_helper.dart';

void main() {
  late Directory tempDir;
  final districtRepo = DistrictRepository();
  final institutionRepo = InstitutionRepository();
  final memberRepo = MemberRepository();

  setUp(() async {
    tempDir = await openFreshTestDatabase();
  });

  tearDown(() async {
    await closeTestDatabase(tempDir);
  });

  test('ينشئ قاعدة البيانات بلا منتسبين مع المقاطعات المرجعية', () async {
    expect(await memberRepo.countAll(), 0);
    expect(await districtRepo.getAll(), isNotEmpty);
  });

  test('يضيف مقاطعة ثم مؤسسة تابعة لها ثم منتسبًا فيها', () async {
    final now = DateTime.now().toIso8601String();
    final districtId = await districtRepo.create(
      District(name: 'نواكشوط الغربية', createdAt: now),
    );
    final institutionId = await institutionRepo.create(
      Institution(
        districtId: districtId,
        name: 'ثانوية الميناء',
        createdAt: now,
      ),
    );
    final memberId = await memberRepo.create(
      Member(
        districtId: districtId,
        institutionId: institutionId,
        name: 'أحمد ولد محمد',
        guide: 'AH-001',
        createdAt: now,
        updatedAt: now,
      ),
    );

    final fetched = await memberRepo.getById(memberId);
    expect(fetched, isNotNull);
    expect(fetched!.name, 'أحمد ولد محمد');
    expect(fetched.districtId, districtId);
    expect(fetched.institutionId, institutionId);
    expect(await memberRepo.countAll(), 1);
    expect(await institutionRepo.countMembers(institutionId), 1);
  });

  test('البحث بالاسم الجزئي والدليل المالي يعمل عبر الفهارس', () async {
    final now = DateTime.now().toIso8601String();
    final districtId = await districtRepo.create(
      District(name: 'د1', createdAt: now),
    );
    final institutionId = await institutionRepo.create(
      Institution(districtId: districtId, name: 'م1', createdAt: now),
    );

    for (final entry in [
      ('فاطمة منت أحمد', 'FT-1'),
      ('محمد ولد سيدي', 'MD-2'),
      ('مريم بنت الشيخ', 'MR-3'),
    ]) {
      await memberRepo.create(
        Member(
          districtId: districtId,
          institutionId: institutionId,
          name: entry.$1,
          guide: entry.$2,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }

    final byName = await memberRepo.search(query: 'محمد');
    expect(byName.map((m) => m.name), contains('محمد ولد سيدي'));

    final byGuide = await memberRepo.search(query: 'FT-1');
    expect(byGuide.single.name, 'فاطمة منت أحمد');

    expect(await memberRepo.countSearch(query: 'منت'), 1);
  });

  test('الأرشفة (الحذف الناعم) تُخفي المنتسب من countAll الافتراضي لكنه يبقى قابلًا للاسترجاع', () async {
    final now = DateTime.now().toIso8601String();
    final districtId = await districtRepo.create(
      District(name: 'د', createdAt: now),
    );
    final institutionId = await institutionRepo.create(
      Institution(districtId: districtId, name: 'م', createdAt: now),
    );
    final memberId = await memberRepo.create(
      Member(
        districtId: districtId,
        institutionId: institutionId,
        name: 'منتسب للأرشفة',
        createdAt: now,
        updatedAt: now,
      ),
    );

    await memberRepo.archive(memberId, DateTime.now().toIso8601String());

    expect(await memberRepo.countAll(), 0);
    expect(await memberRepo.countAll(includeArchived: true), 1);
    final archived = await memberRepo.getById(memberId);
    expect(archived!.isArchived, isTrue);

    await memberRepo.unarchive(memberId, DateTime.now().toIso8601String());
    expect(await memberRepo.countAll(), 1);
  });

  test('date-only edit is persisted and queued without altering adjacent member fields', () async {
    final now = DateTime.now().toIso8601String();
    final districtId = await districtRepo.create(
      District(name: 'date district', createdAt: now),
    );
    final institutionId = await institutionRepo.create(
      Institution(districtId: districtId, name: 'date school', createdAt: now),
    );
    final id = await memberRepo.create(
      Member(
        districtId: districtId,
        institutionId: institutionId,
        name: 'member date',
        notes: 'keep',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await memberRepo.updateJoinedOn(id, DateTime(2024, 9, 15));
    final updated = (await memberRepo.getById(id))!;
    expect(updated.joinedOn, '2024-09-15');
    expect(updated.createdAt, now);
    expect(updated.notes, 'keep');
    final db = await AppDatabase.instance.database;
    final queue = await db.query(
      'sync_outbox',
      where: 'table_name=? AND local_row_id=?',
      whereArgs: ['members', id],
      orderBy: 'id DESC',
    );
    final payload = jsonDecode(queue.first['payload_json'] as String);
    expect(payload['joined_on'], '2024-09-15');
    expect(payload['_joined_on_only'], true);
    expect(payload['sync_uuid'], isNotEmpty);
    expect(
      RolePermissions.can(AppRole.member, Permission.editMembershipDate),
      false,
    );
    expect(
      RolePermissions.can(
        AppRole.financeSecretary,
        Permission.editMembershipDate,
      ),
      false,
    );
    expect(
      RolePermissions.can(
        AppRole.regionalCaptain,
        Permission.editMembershipDate,
      ),
      true,
    );
    PermissionService.currentUser = null;
    await expectLater(
      memberRepo.updateJoinedOn(id, DateTime(2024, 10, 1)),
      throwsStateError,
    );
    expect((await memberRepo.getById(id))!.joinedOn, '2024-09-15');
  });

  test(
    'حذف مقاطعة بها مؤسسة يفشل بسبب ON DELETE RESTRICT (سلامة العلاقات)',
    () async {
      final now = DateTime.now().toIso8601String();
      final districtId = await districtRepo.create(
        District(name: 'محمية', createdAt: now),
      );
      await institutionRepo.create(
        Institution(districtId: districtId, name: 'مؤسسة', createdAt: now),
      );

      expect(() => districtRepo.delete(districtId), throwsException);
    },
  );
}
