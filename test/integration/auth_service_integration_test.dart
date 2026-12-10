import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tam_mobile/services/auth_service.dart';
import 'package:tam_mobile/repositories/user_repository.dart';
import 'package:tam_mobile/services/secure_kv_store.dart';

import 'test_helper.dart';

void main() {
  late Directory tempDir;
  late AuthService auth;
  late InMemorySecureKvStore storage;

  setUp(() async {
    tempDir = await openFreshTestDatabase();
    // تخزين آمن وهمي في الذاكرة بدل flutter_secure_storage الحقيقي
    // (الذي يحتاج قناة منصّة غير متوفرة في اختبار Dart عادي) — لكن
    // بقية طبقة AuthService/UserRepository حقيقية بالكامل فوق
    // قاعدة بيانات SQLite حقيقية.
    storage = InMemorySecureKvStore();
    auth = AuthService(storage: storage);
  });

  tearDown(() async {
    await closeTestDatabase(tempDir);
  });

  test(
      'مسؤول الاختبار يسجّل الدخول ويُطلَب منه تغيير كلمة المرور',
      () async {
    final outcome = await auth.login('admin', fixtureAdminPassword);
    expect(outcome.result, LoginResult.mustChangePassword);
    expect(outcome.user, isNotNull);
    expect(await auth.hasActiveSession(), isTrue);
  });

  test('كلمة مرور خاطئة تُرفَض ولا تُنشئ جلسة', () async {
    final outcome = await auth.login('admin', 'كلمة خاطئة');
    expect(outcome.result, LoginResult.wrongPassword);
    expect(await auth.hasActiveSession(), isFalse);
  });

  test(
      'تغيير كلمة المرور يسمح بتسجيل دخول ناجح كامل لاحقًا بلا إجبار على التغيير',
      () async {
    final first = await auth.login('admin', fixtureAdminPassword);
    expect(
      await auth.changePassword(first.user!.id, 'كلمة_جديدة_قوية',
          currentPassword: fixtureAdminPassword),
      PasswordChangeResult.changed,
    );

    final second = await auth.login('admin', 'كلمة_جديدة_قوية');
    expect(second.result, LoginResult.success);

    // كلمة المرور القديمة لم تعد صالحة بعد التغيير.
    final oldAttempt = await auth.login('admin', fixtureAdminPassword);
    expect(oldAttempt.result, LoginResult.wrongPassword);
  });

  test(
      '5 محاولات فاشلة متتالية تقفل الحساب مؤقتًا، وحتى كلمة المرور الصحيحة تُرفَض أثناء القفل',
      () async {
    for (var i = 0; i < 4; i++) {
      final outcome = await auth.login('admin', 'خطأ');
      expect(outcome.result, LoginResult.wrongPassword);
    }
    final fifthAttempt = await auth.login('admin', 'خطأ');
    expect(fifthAttempt.result, LoginResult.locked);

    final correctButLocked = await auth.login('admin', fixtureAdminPassword);
    expect(correctButLocked.result, LoginResult.locked);
  });

  test('تسجيل الخروج يُنهي الجلسة فعليًا', () async {
    await auth.login('admin', fixtureAdminPassword);
    expect(await auth.hasActiveSession(), isTrue);
    await auth.logout();
    expect(await auth.hasActiveSession(), isFalse);
  });
  Future<void> ageSession() => storage.write('tam_last_activity',
      DateTime.now().subtract(const Duration(days: 2)).toIso8601String());

  test('ordinary shared-device sessions still time out', () async {
    await auth.login('admin', fixtureAdminPassword);
    await ageSession();
    expect(await AuthService(storage: storage).isSessionExpired(), isTrue);
  });

  test('remembered sessions survive reopening without saving the password',
      () async {
    await auth.login('admin', fixtureAdminPassword, rememberDevice: true);
    await ageSession();
    final reopened = AuthService(storage: storage);
    expect(await reopened.hasActiveSession(), isTrue);
    expect(await reopened.isSessionExpired(), isFalse);
    expect(await storage.read('tam_remember_device'), isNot(fixtureAdminPassword));
    await reopened.logout();
    expect(await reopened.hasActiveSession(), isFalse);
    expect(await storage.read('tam_remember_device'), isNull);
  });

  test('wrong current password cannot change the account', () async {
    final first = await auth.login('admin', fixtureAdminPassword);
    await expectLater(
      auth.changePassword(first.user!.id, 'NewFixtureSecret-29',
          currentPassword: 'wrong-old-password'),
      throwsA(isA<PasswordChangeException>().having(
        (error) => error.reason,
        'reason',
        PasswordChangeFailure.currentPasswordIncorrect,
      )),
    );
    expect((await auth.login('admin', fixtureAdminPassword)).result,
        LoginResult.mustChangePassword);
  });

  test('signed-in user cannot change another local account', () async {
    await auth.login('admin', fixtureAdminPassword);
    final other = (await UserRepository().getByUsername('finance'))!;
    await expectLater(
      auth.changePassword(other.id, 'NewFixtureSecret-29',
          currentPassword: fixtureAdminPassword),
      throwsA(isA<PasswordChangeException>().having(
        (error) => error.reason,
        'reason',
        PasswordChangeFailure.sessionChanged,
      )),
    );
  });

  test('forced onboarding works once without repeating the temporary password',
      () async {
    final first = await auth.login('admin', fixtureAdminPassword);
    final account = first.user!;
    expect(
      await auth.changePassword(account.id, 'NewFixtureSecret-29',
          currentPassword: '', allowTemporaryOnboarding: true),
      PasswordChangeResult.changed,
    );
    await expectLater(
      auth.changePassword(account.id, 'DifferentFixtureSecret-30',
          currentPassword: '', allowTemporaryOnboarding: true),
      throwsA(isA<PasswordChangeException>().having(
        (error) => error.reason,
        'reason',
        PasswordChangeFailure.currentPasswordRequired,
      )),
    );
  });

  test('remembering does not skip a required password change', () async {
    final login = await auth.login('admin', fixtureAdminPassword, rememberDevice: true);
    expect(login.result, LoginResult.mustChangePassword);
    expect((await auth.currentUser())?.mustChangePassword, isTrue);
  });
}
