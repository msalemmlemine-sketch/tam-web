import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/screens/members/admin_member_card_screen.dart';
import 'package:tam_mobile/screens/members/member_card_screen.dart';
import 'package:tam_mobile/screens/settings/service_readiness_screen.dart';
import 'package:tam_mobile/services/permission_service.dart';

AppUser account(AppRole role, {bool active = true, bool locked = false}) =>
    AppUser(
      id: 1,
      username: 'fixture',
      passwordHash: '',
      passwordSalt: '',
      displayName: 'Fixture',
      cloudUserId: '20000000-0000-4000-8000-000000000001',
      role: role,
      isActive: active,
      mustChangePassword: locked,
      failedAttempts: 0,
    );

void main() {
  tearDown(() => PermissionService.currentUser = null);

  test('admin issuance requires an active, unlocked matching session', () {
    bool allowed(AppRole role, String? session, {bool locked = false}) =>
        canCreateAdminMemberCard(
          role: role,
          active: true,
          mustChangePassword: locked,
          accountUid: 'fixture',
          sessionUid: session,
        );
    expect(allowed(AppRole.administrator, 'fixture'), isTrue);
    expect(allowed(AppRole.administrator, null), isFalse);
    expect(allowed(AppRole.administrator, 'other'), isFalse);
    expect(allowed(AppRole.administrator, 'fixture', locked: true), isFalse);
    expect(allowed(AppRole.organizationSecretary, 'fixture'), isFalse);
    expect(allowed(AppRole.member, 'fixture'), isFalse);
  });

  test(
    'service status excludes member, auditor, inactive and locked accounts',
    () {
      for (final u in [
        account(AppRole.member),
        account(AppRole.auditor),
        account(AppRole.administrator, active: false),
        account(AppRole.administrator, locked: true),
      ]) {
        PermissionService.currentUser = u;
        expect(ServiceReadinessScreen.allowed, isFalse);
      }
      PermissionService.currentUser = account(AppRole.administrator);
      expect(ServiceReadinessScreen.allowed, isTrue);
    },
  );

  testWidgets(
    'service status shows no cached result when cloud is unavailable',
    (tester) async {
      PermissionService.currentUser = account(AppRole.administrator);
      await tester.pumpWidget(
        const MaterialApp(home: ServiceReadinessScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text('حالة الخدمات'), findsOneWidget);
      expect(
        find.text('الخادم غير مضبوط في نسخة التطبيق هذه.'),
        findsOneWidget,
      );
      expect(find.text('الترقيم التسلسلي للبراكنة'), findsNothing);
    },
  );

  testWidgets('anonymous browser sees neither card issue nor verify entry', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [MyMemberCardButton(), MemberCardVerifyTile()],
          ),
        ),
      ),
    );
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(ListTile), findsNothing);
  });
}
