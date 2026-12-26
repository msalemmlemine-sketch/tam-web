import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/brakna_document_seal.dart';
import 'package:tam_mobile/services/collection_report_service.dart';
import 'package:tam_mobile/services/dues_adjustment_service.dart';
import 'package:tam_mobile/services/permission_service.dart';

AppUser account(AppRole role, {bool active = true, bool locked = false}) =>
    AppUser(id: 1, username: 'fixture', passwordHash: '', passwordSalt: '',
      displayName: 'Fixture', role: role, mustChangePassword: locked,
      failedAttempts: 0, isActive: active);

void main() {
  tearDown(() {
    PermissionService.currentUser = null;
    BraknaDocumentSeal.clear();
  });
  test('admin-only debt adjustment role; no anonymous seal access', () {
    for (final actor in [
      null, account(AppRole.member), account(AppRole.auditor),
      account(AppRole.financeSecretary), account(AppRole.regionalCaptain),
      account(AppRole.administrator, active: false),
      account(AppRole.administrator, locked: true),
    ]) {
      PermissionService.currentUser = actor;
      expect(DuesAdjustmentService.canManage, false);
      expect(BraknaDocumentSeal.canManage, false);
    }
    PermissionService.currentUser = account(AppRole.administrator);
    expect(DuesAdjustmentService.canManage, true);
    expect(BraknaDocumentSeal.canManage, false); // No verified cloud session.
  });
  test('report denies anonymous, member, auditor and locked account', () async {
    for (final actor in [
      null, account(AppRole.member), account(AppRole.auditor),
      account(AppRole.administrator, locked: true),
    ]) {
      PermissionService.currentUser = actor;
      await expectLater(
        CollectionReportService().load(from: DateTime(2026), through: DateTime(2026, 1, 31)),
        throwsStateError,
      );
    }
  });
  test('regional seal scope rejects empty, unknown or duplicate district', () {
    expect(BraknaDocumentSeal.scopeIsBrakna({'a', 'b'}, ['ألاك', 'بوكي']), true);
    expect(BraknaDocumentSeal.scopeIsBrakna({}, []), false);
    expect(BraknaDocumentSeal.scopeIsBrakna({'a'}, ['نواكشوط']), false);
    expect(BraknaDocumentSeal.scopeIsBrakna({'a', 'b'}, ['ألاك', 'ألاك']), false);
  });
}
