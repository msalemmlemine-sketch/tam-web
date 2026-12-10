import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/models/app_role.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/screens/auth/change_password_screen.dart';
import 'package:tam_mobile/services/auth_service.dart';
import 'package:tam_mobile/services/permission_service.dart';

class _AuthFixture extends AuthService {
  final completion = Completer<PasswordChangeResult>();
  String? submittedNewPassword;
  String? submittedCurrentPassword;

  @override
  Future<PasswordChangeResult> changePassword(
    int userId,
    String newPassword, {
    required String currentPassword,
    bool allowTemporaryOnboarding = false,
  }) {
    submittedNewPassword = newPassword;
    submittedCurrentPassword = currentPassword;
    return completion.future;
  }
}

void main() {
  setUp(() {
    PermissionService.currentUser = const AppUser(
      id: 17,
      username: 'fixture',
      passwordHash: '',
      passwordSalt: '',
      displayName: 'fixture',
      role: AppRole.member,
      mustChangePassword: false,
      failedAttempts: 0,
    );
  });
  tearDown(() {
    PermissionService.currentUser = null;
  });

  Future<void> fillAndSubmit(WidgetTester tester, _AuthFixture auth,
      {required bool consent}) async {
    await tester.pumpWidget(MaterialApp(
      home:
          ChangePasswordScreen(userId: 17, isForced: false, authService: auth),
    ));
    for (final (label, value) in [
      ('كلمة المرور الحالية', 'fixture-old'),
      ('كلمة المرور الجديدة', 'fixture-new'),
      ('تأكيد كلمة المرور الجديدة', 'fixture-new'),
    ]) {
      await tester.enterText(find.widgetWithText(TextFormField, label), value);
    }
    if (consent) await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('حفظ كلمة المرور الجديدة'));
    await tester.pump();
    expect(auth.submittedNewPassword, 'fixture-new');
    expect(auth.submittedCurrentPassword, 'fixture-old');
    expect(
        tester.testTextInput.log.where((call) =>
            call.method == 'TextInput.finishAutofillContext' &&
            call.arguments == true),
        isEmpty);
  }

  for (final consent in [false, true]) {
    testWidgets('OS autofill commit after confirmation is opt-in: $consent',
        (tester) async {
      final auth = _AuthFixture();
      await fillAndSubmit(tester, auth, consent: consent);
      auth.completion.complete(PasswordChangeResult.changedNeedsRefresh);
      await tester.pumpAndSettle();
      expect(
          tester.testTextInput.log.where((call) =>
              call.method == 'TextInput.finishAutofillContext' &&
              call.arguments == true),
          consent ? isNotEmpty : isEmpty);
      expect(find.textContaining('تغيّرت كلمة المرور'), findsOneWidget);
      expect(find.text('حفظ كلمة المرور الجديدة'), findsNothing);
    });
  }

  testWidgets('a field changed in flight is not sent to OS password manager',
      (tester) async {
    final auth = _AuthFixture();
    await fillAndSubmit(tester, auth, consent: true);
    final password = find.descendant(
      of: find.widgetWithText(TextFormField, 'كلمة المرور الجديدة'),
      matching: find.byType(EditableText),
    );
    tester.widget<EditableText>(password).controller.text = 'different-text';
    auth.completion.complete(PasswordChangeResult.changedNeedsRefresh);
    await tester.pumpAndSettle();
    expect(
        tester.testTextInput.log.where((call) =>
            call.method == 'TextInput.finishAutofillContext' &&
            call.arguments == true),
        isEmpty);
  });
}
