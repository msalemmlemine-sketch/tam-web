import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/app_role.dart';
import '../core/database/app_database.dart';
import '../repositories/user_repository.dart';
import 'cloud_config.dart';
import 'permission_service.dart';
import 'secure_kv_store.dart';
import 'supabase_service.dart';
import 'cloud_realtime_sync.dart';
import 'cloud_sync_engine.dart';

enum LoginResult { success, wrongPassword, locked, mustChangePassword }

enum PasswordChangeResult { changed, changedNeedsRefresh }

enum PasswordChangeFailure {
  currentPasswordIncorrect,
  currentPasswordRequired,
  tooManyAttempts,
  sessionChanged,
  invalidNewPassword,
  reauthenticationRequired,
  verificationUnavailable,
  outcomeUnknown,
}

class PasswordChangeException implements Exception {
  const PasswordChangeException(this.reason);
  final PasswordChangeFailure reason;
}

class AuthService {
  AuthService({UserRepository? userRepository, SecureKvStore? storage})
      : _users = userRepository ?? UserRepository(),
        _storage = storage ?? FlutterSecureKvStore();

  final UserRepository _users;
  final SecureKvStore _storage;
  static const _sessionKey = 'tam_session_user_id';
  static const _lastActivityKey = 'tam_last_activity';
  static const _rememberDeviceKey = 'tam_remember_device';

  String? lastError;

  String _emailForUsername(String value) {
    final v = value.trim().toLowerCase();
    return v.contains('@') ? v : '$v@tam.local';
  }

  Future<({LoginResult result, AppUser? user})> login(
    String username,
    String password, {
    bool rememberDevice = false,
  }) async {
    lastError = null;
    if (CloudConfig.enabled) {
      try {
        final res = await SupabaseService.client.auth.signInWithPassword(
          email: _emailForUsername(username),
          password: password,
        );
        final authUser = res.user;
        if (authUser == null) {
          lastError =
              'Supabase لم يُرجع مستخدمًا بعد signInWithPassword (بلا استثناء).';
          return (result: LoginResult.wrongPassword, user: null);
        }
        final user = await _loadCloudProfile(authUser.id);
        if (user == null || !user.isActive) {
          lastError = user == null
              ? 'تم الدخول في Supabase Auth لكن لا يوجد صف مطابق في جدول profiles لهذا المستخدم (${authUser.id}).'
              : 'الحساب موجود لكنه معطّل (is_active = false).';
          await SupabaseService.client.auth.signOut();
          return (result: LoginResult.locked, user: user);
        }
        await _saveSession(user.id, rememberDevice);
        await _touchActivity();
        PermissionService.currentUser = user;
        if (user.mustChangePassword) {
          return (result: LoginResult.mustChangePassword, user: user);
        }
        await CloudRealtimeSync.instance.start();
        await CloudSyncEngine().sync();
        // The initial pull may have created the member record on this device.
        final refreshed = await _loadCloudProfile(authUser.id);
        if (refreshed == null || !refreshed.isActive) {
          await logout();
          return (result: LoginResult.locked, user: null);
        }
        PermissionService.currentUser = refreshed;
        return (
          result: refreshed.mustChangePassword
              ? LoginResult.mustChangePassword
              : LoginResult.success,
          user: refreshed,
        );
      } on AuthException catch (e) {
        lastError = 'AuthException: ${e.message} (status: ${e.statusCode})';
        return (result: LoginResult.wrongPassword, user: null);
      } catch (_) {
        // A cloud account must not fall back to an old local role/password.
        await logout();
        lastError =
            'تعذّر التحقق من الحساب السحابي. تحقق من الاتصال وأعد المحاولة.';
        return (result: LoginResult.wrongPassword, user: null);
      }
    }

    final user = await _users.getByUsername(username.trim());
    if (user == null) {
      lastError ??= 'لا يوجد مستخدم محلي بهذا الاسم في SQLite.';
      return (result: LoginResult.wrongPassword, user: null);
    }
    if (!user.isActive) {
      lastError = 'الحساب معطّل محليًا (is_active = false).';
      return (result: LoginResult.locked, user: user);
    }
    final until = DateTime.tryParse(user.lockedUntil ?? '');
    final now = DateTime.now();
    if (until != null && until.isAfter(now)) {
      return (result: LoginResult.locked, user: user);
    }
    final ok = await _users.verifyLocalPassword(user, password);
    if (!ok) {
      final attempts = (until == null ? user.failedAttempts : 0) + 1;
      final locked = attempts >= 5;
      await _users.recordFailedAttempt(
        user.id,
        attempts,
        lockedUntil: locked
            ? now.add(const Duration(minutes: 15)).toIso8601String()
            : null,
      );
      lastError = 'كلمة المرور المحلية غير مطابقة (SQLite).';
      return (
        result: locked ? LoginResult.locked : LoginResult.wrongPassword,
        user: user,
      );
    }
    await _users.resetFailedAttempts(user.id);
    await _saveSession(user.id, rememberDevice);
    await _touchActivity();
    PermissionService.currentUser = user;
    return (
      result: user.mustChangePassword
          ? LoginResult.mustChangePassword
          : LoginResult.success,
      user: user,
    );
  }

  Future<AppUser?> _loadCloudProfile(String authId) async {
    final row = await SupabaseService.client
        .from('profiles')
        .select(
          'id,username,display_name,role,member_sync_uuid,is_active,must_change_password',
        )
        .eq('id', authId)
        .maybeSingle();
    if (row == null) return null;

    // The per-device SQLite ID is never used as a cloud identity.
    int? localMemberId;
    final memberSync = row['member_sync_uuid'] as String?;
    if (memberSync != null) {
      final db = await AppDatabase.instance.database;
      final member = await db.query(
        'members',
        where: 'sync_uuid = ?',
        whereArgs: [memberSync],
        limit: 1,
      );
      if (member.isNotEmpty) localMemberId = member.first['id'] as int;
    }
    return _users.cacheCloudUser(
      cloudUserId: authId,
      username: (row['username'] as String?) ?? authId,
      displayName: (row['display_name'] as String?) ?? '',
      role: AppRoleX.fromKey(row['role'] as String?),
      memberId: localMemberId,
      isActive: row['is_active'] == true,
      mustChangePassword: row['must_change_password'] as bool? ?? false,
    );
  }

  Future<PasswordChangeResult> changePassword(
    int userId,
    String newPassword, {
    required String currentPassword,
    bool allowTemporaryOnboarding = false,
  }) async {
    if (newPassword.length < 8 || newPassword == currentPassword) {
      throw const PasswordChangeException(
          PasswordChangeFailure.invalidNewPassword);
    }

    if (CloudConfig.enabled) {
      final account = PermissionService.currentUser;
      final authId = SupabaseService.user?.id;
      if (authId == null ||
          account?.id != userId ||
          account?.cloudUserId != authId ||
          account?.isActive != true) {
        throw const PasswordChangeException(
            PasswordChangeFailure.sessionChanged);
      }
      final forcedWithExistingSession = allowTemporaryOnboarding &&
          account?.mustChangePassword == true &&
          currentPassword.isEmpty;
      if (!forcedWithExistingSession) {
        if (currentPassword.isEmpty) {
          throw const PasswordChangeException(
              PasswordChangeFailure.currentPasswordRequired);
        }
        await _verifyCloudPassword(authId, currentPassword);
      }
      if (SupabaseService.user?.id != authId ||
          PermissionService.currentUser?.id != userId) {
        throw const PasswordChangeException(
            PasswordChangeFailure.sessionChanged);
      }

      try {
        final response = await SupabaseService.client.auth.updateUser(
          UserAttributes(
              currentPassword: currentPassword.isEmpty ? null : currentPassword,
              password: newPassword),
        );
        if (response.user?.id != authId) {
          throw const PasswordChangeException(
              PasswordChangeFailure.outcomeUnknown);
        }
      } on AuthException catch (error) {
        final reason = switch (error.code) {
          'current_password_mismatch' ||
          'invalid_credentials' =>
            PasswordChangeFailure.currentPasswordIncorrect,
          'current_password_required' =>
            PasswordChangeFailure.currentPasswordRequired,
          'reauthentication_needed' ||
          'reauthentication_not_valid' ||
          'insufficient_aal' =>
            PasswordChangeFailure.reauthenticationRequired,
          'weak_password' ||
          'same_password' ||
          'validation_failed' =>
            PasswordChangeFailure.invalidNewPassword,
          'over_request_rate_limit' => PasswordChangeFailure.tooManyAttempts,
          'session_not_found' ||
          'user_not_found' =>
            PasswordChangeFailure.sessionChanged,
          _ => PasswordChangeFailure.outcomeUnknown,
        };
        throw PasswordChangeException(reason);
      } on PasswordChangeException {
        rethrow;
      } catch (_) {
        // The response may have been lost after the server applied the change.
        throw const PasswordChangeException(
            PasswordChangeFailure.outcomeUnknown);
      }

      // Auth already confirmed the new password. A later RPC/pull failure must
      // not be reported as a rejected password change or prompt a blind retry.
      try {
        if (SupabaseService.user?.id != authId ||
            PermissionService.currentUser?.id != userId) {
          return PasswordChangeResult.changedNeedsRefresh;
        }
        var refreshed = await _loadCloudProfile(authId);
        if (refreshed?.mustChangePassword == true) {
          await SupabaseService.client.rpc('clear_must_change_password');
          refreshed = await _loadCloudProfile(authId);
        }
        if (account?.mustChangePassword == true &&
            refreshed?.role == AppRole.member &&
            refreshed?.memberId == null) {
          // A first sign-in may not yet have the member's ledger on this phone.
          await CloudSyncEngine().sync();
          refreshed = await _loadCloudProfile(authId);
        }
        if (SupabaseService.user?.id != authId ||
            refreshed?.isActive != true ||
            refreshed?.mustChangePassword != false) {
          return PasswordChangeResult.changedNeedsRefresh;
        }
        PermissionService.currentUser = refreshed;
        return PasswordChangeResult.changed;
      } catch (_) {
        return PasswordChangeResult.changedNeedsRefresh;
      }
    }

    final session = await _storage.read(_sessionKey);
    final user = await _users.getById(userId);
    if (session != userId.toString() ||
        user?.isActive != true ||
        await isSessionExpired()) {
      throw const PasswordChangeException(PasswordChangeFailure.sessionChanged);
    }
    final lockedUntil = DateTime.tryParse(user!.lockedUntil ?? '');
    final now = DateTime.now();
    if (lockedUntil != null && lockedUntil.isAfter(now)) {
      throw const PasswordChangeException(
          PasswordChangeFailure.tooManyAttempts);
    }
    final forcedWithExistingSession = allowTemporaryOnboarding &&
        user.mustChangePassword &&
        currentPassword.isEmpty;
    if (!forcedWithExistingSession && currentPassword.isEmpty) {
      throw const PasswordChangeException(
          PasswordChangeFailure.currentPasswordRequired);
    }
    if (!forcedWithExistingSession &&
        !await _users.verifyLocalPassword(user, currentPassword)) {
      final attempts = (lockedUntil == null ? user.failedAttempts : 0) + 1;
      await _users.recordFailedAttempt(userId, attempts,
          lockedUntil: attempts >= 5
              ? now.add(const Duration(minutes: 15)).toIso8601String()
              : null);
      throw PasswordChangeException(attempts >= 5
          ? PasswordChangeFailure.tooManyAttempts
          : PasswordChangeFailure.currentPasswordIncorrect);
    }
    if (await _storage.read(_sessionKey) != session) {
      throw const PasswordChangeException(PasswordChangeFailure.sessionChanged);
    }
    await _users.updateLocalPassword(userId, newPassword);
    try {
      await _users.resetFailedAttempts(userId);
      await currentUser();
      return PasswordChangeResult.changed;
    } catch (_) {
      return PasswordChangeResult.changedNeedsRefresh;
    }
  }

  Future<void> _verifyCloudPassword(
      String authId, String currentPassword) async {
    final original = SupabaseService.user;
    if (original == null ||
        original.id != authId ||
        (original.email == null && original.phone == null)) {
      throw const PasswordChangeException(PasswordChangeFailure.sessionChanged);
    }

    // GoTrue verifies currentPassword during update only if the project's
    // server policy requires it. Authenticate again in a separate in-memory
    // client and revoke only that ephemeral session before making any change.
    final verifier = SupabaseClient(
      CloudConfig.url,
      CloudConfig.publishableKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    try {
      AuthResponse grant;
      try {
        grant = await verifier.auth.signInWithPassword(
          email: original.email,
          phone: original.email == null ? original.phone : null,
          password: currentPassword,
        );
      } on AuthException catch (error) {
        final reason = switch (error.code) {
          'invalid_credentials' =>
            PasswordChangeFailure.currentPasswordIncorrect,
          'over_request_rate_limit' => PasswordChangeFailure.tooManyAttempts,
          _ => PasswordChangeFailure.verificationUnavailable,
        };
        throw PasswordChangeException(reason);
      } catch (_) {
        throw const PasswordChangeException(
            PasswordChangeFailure.verificationUnavailable);
      }

      try {
        if (verifier.auth.currentSession != null) {
          await verifier.auth.signOut(scope: SignOutScope.local);
        }
      } catch (_) {
        throw const PasswordChangeException(
            PasswordChangeFailure.verificationUnavailable);
      }
      if (grant.user?.id != authId || grant.session == null) {
        throw const PasswordChangeException(
            PasswordChangeFailure.sessionChanged);
      }
    } finally {
      await verifier.dispose();
    }
  }

  Future<void> logout() async {
    if (CloudConfig.enabled && SupabaseService.session != null) {
      try {
        await SupabaseService.client.auth.signOut();
      } catch (_) {}
    }
    PermissionService.currentUser = null;
    await _storage.delete(_sessionKey);
    await _storage.delete(_lastActivityKey);
    await _storage.delete(_rememberDeviceKey);
  }

  Future<AppUser?> currentUser() async {
    PermissionService.currentUser = null;
    if (CloudConfig.enabled) {
      final authUser = SupabaseService.user;
      if (authUser == null) return null;
      final user = await _loadCloudProfile(authUser.id);
      if (user?.isActive != true) return null;
      return PermissionService.currentUser = user;
    }
    final id = await _storage.read(_sessionKey);
    final userId = int.tryParse(id ?? '');
    if (userId == null) return null;
    final user = await _users.getById(userId);
    if (user?.isActive != true) return null;
    return PermissionService.currentUser = user;
  }

  Future<bool> hasActiveSession() async => CloudConfig.enabled
      ? SupabaseService.session != null
      : (await _storage.read(_sessionKey)) != null;

  Future<void> _saveSession(int id, bool rememberDevice) async {
    if (rememberDevice) {
      await _storage.write(_rememberDeviceKey, id.toString());
    } else {
      await _storage.delete(_rememberDeviceKey);
    }
    await _storage.write(_sessionKey, id.toString());
  }

  Future<void> _touchActivity() async =>
      _storage.write(_lastActivityKey, DateTime.now().toIso8601String());

  Future<bool> isSessionExpired({int idleMinutes = 15}) async {
    final id = await _storage.read(_sessionKey);
    final rememberedId = await _storage.read(_rememberDeviceKey);
    if (id != null && id == rememberedId) return false;
    final lastActivity = await _storage.read(_lastActivityKey);
    if (lastActivity == null) return false;
    final last = DateTime.tryParse(lastActivity);
    if (last == null) return false;
    return DateTime.now().difference(last) > Duration(minutes: idleMinutes);
  }

  Future<void> refreshActivity() => _touchActivity();
}
