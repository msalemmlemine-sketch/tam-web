import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/screens/auth/login_screen.dart';
import 'package:tam_mobile/services/auth_service.dart';

class _FakeAuth extends AuthService {
  _FakeAuth(this.result);

  final LoginResult result;

  @override
  Future<({LoginResult result, AppUser? user})> login(
      String username, String password,
      {bool rememberDevice = false}) async {
    return (result: result, user: null);
  }
}

Iterable<Object?> _autofillChoices(WidgetTester tester) =>
    tester.testTextInput.log
        .where((call) => call.method == 'TextInput.finishAutofillContext')
        .map((call) => call.arguments);

Future<void> _submit(
  WidgetTester tester,
  LoginResult result, {
  required bool chooseSave,
}) async {
  await tester.binding.setSurfaceSize(const Size(480, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester
      .pumpWidget(MaterialApp(home: LoginScreen(auth: _FakeAuth(result))));
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), 'widget-test');
  await tester.enterText(fields.at(1), 'not-a-real-password');
  if (chooseSave) {
    final toggle = find.text('حفظ كلمة المرور في مدير أندرويد');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pump();
  }
  final submit = find.widgetWithText(FilledButton, 'تسجيل الدخول');
  await tester.ensureVisible(submit);
  await tester.tap(submit);
  await tester.pump();
}

void main() {
  testWidgets('save prompt is requested on successful explicit opt-in',
      (tester) async {
    await _submit(tester, LoginResult.success, chooseSave: true);
    expect(_autofillChoices(tester), contains(true));
  });

  testWidgets('successful login does not request a save by default',
      (tester) async {
    await _submit(tester, LoginResult.success, chooseSave: false);
    expect(_autofillChoices(tester), contains(false));
    expect(_autofillChoices(tester), isNot(contains(true)));
  });

  testWidgets('rejected password is never offered to the password manager',
      (tester) async {
    await _submit(tester, LoginResult.wrongPassword, chooseSave: true);
    expect(_autofillChoices(tester), isNot(contains(true)));
  });
}
