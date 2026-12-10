import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/database/app_database.dart';
import '../models/app_role.dart';
import '../services/cloud_config.dart';
import '../services/permission_service.dart';

class AppUser {
  final int id;
  final String username;
  final String passwordHash;
  final String passwordSalt;
  final String displayName;
  final AppRole role;
  final bool mustChangePassword;
  final int failedAttempts;
  final String? lockedUntil;
  final int? memberId;
  final String? cloudUserId;
  final bool isActive;

  const AppUser({
    required this.id,
    required this.username,
    required this.passwordHash,
    required this.passwordSalt,
    required this.displayName,
    this.role = AppRole.member,
    required this.mustChangePassword,
    required this.failedAttempts,
    this.lockedUntil,
    this.memberId,
    this.cloudUserId,
    this.isActive = true,
  });

  factory AppUser.fromMap(Map<String, Object?> map) => AppUser(
        id: map['id'] as int,
        username: map['username'] as String,
        passwordHash: map['password_hash'] as String,
        passwordSalt: map['password_salt'] as String,
        displayName: map['display_name'] as String,
        role: AppRoleX.fromKey(map['role'] as String?),
        mustChangePassword: (map['must_change_password'] as int) == 1,
        failedAttempts: map['failed_attempts'] as int? ?? 0,
        lockedUntil: map['locked_until'] as String?,
        memberId: map['member_id'] as int?,
        cloudUserId: map['cloud_user_id'] as String?,
        isActive: (map['is_active'] as int? ?? 1) == 1,
      );
}

class UserRepository {
  Future<Database> get _db => AppDatabase.instance.database;

  Future<AppUser?> getByUsername(String username) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'username = ?',
      whereArgs: [username],
    );
    if (rows.isEmpty) return null;
    return AppUser.fromMap(rows.first);
  }

  Future<AppUser?> getById(int id) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return AppUser.fromMap(rows.first);
  }

  /// كل الحسابات — تُستخدم من شاشة إدارة الحسابات (المدير فقط).
  /// الحسابات الإدارية أولًا ثم المنتسبون، وأبجديًا داخل كل مجموعة.
  Future<List<AppUser>> getAll() async {
    final db = await _db;
    final rows = await db.query(
      'users',
      orderBy: 'role = "member" ASC, display_name COLLATE NOCASE ASC',
    );
    return rows.map(AppUser.fromMap).toList();
  }

  /// يجلب كل الحسابات من Supabase (للأدمن فقط بفضل السياسة
  /// profiles_select_admin) ويخزّنها محليًا لتظهر في شاشة الحسابات.
  Future<void> syncProfilesFromCloud() async {
    if (!CloudConfig.enabled) return;
    final db = await _db;
    var failures = 0;
    const pageSize = 500;
    for (var offset = 0;; offset += pageSize) {
      final rows = await Supabase.instance.client
          .from('profiles')
          .select(
              'id,username,display_name,role,member_sync_uuid,is_active,must_change_password')
          .order('id')
          .range(offset, offset + pageSize - 1);
      for (final r in rows) {
        final username = r['username'] as String?;
        if (username == null || username.isEmpty) continue;
        int? localMemberId;
        final memberSync = r['member_sync_uuid'] as String?;
        if (memberSync != null) {
          final m = await db.query('members',
              where: 'sync_uuid = ?', whereArgs: [memberSync], limit: 1);
          if (m.isNotEmpty) localMemberId = m.first['id'] as int;
        }
        try {
          await cacheCloudUser(
            cloudUserId: r['id'] as String,
            username: username,
            displayName: (r['display_name'] as String?) ?? username,
            role: AppRoleX.fromKey(r['role'] as String?),
            memberId: localMemberId,
            isActive: r['is_active'] == true,
            mustChangePassword: r['must_change_password'] as bool? ?? false,
          );
        } catch (_) {
          failures++;
        }
      }
      if (rows.length < pageSize) break;
    }
    if (failures > 0) throw StateError('تعذر تحميل $failures من الحسابات.');
  }

  Future<void> recordFailedAttempt(
    int userId,
    int attempts, {
    String? lockedUntil,
  }) async {
    final db = await _db;
    await db.update(
      'users',
      {'failed_attempts': attempts, 'locked_until': lockedUntil},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<void> resetFailedAttempts(int userId) async {
    final db = await _db;
    await db.update(
      'users',
      {'failed_attempts': 0, 'locked_until': null},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<void> updatePassword({
    required int userId,
    required String passwordHash,
    required String passwordSalt,
  }) async {
    final db = await _db;
    await db.update(
      'users',
      {
        'password_hash': passwordHash,
        'password_salt': passwordSalt,
        'must_change_password': 0,
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<void> clearMustChangePassword(int userId) async {
    final db = await _db;
    await db.update(
      'users',
      {'must_change_password': 0},
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<bool> verifyLocalPassword(AppUser user, String password) async {
    final hash = _hash(password, user.passwordSalt);
    return hash == user.passwordHash;
  }

  Future<void> updateLocalPassword(int userId, String password) async {
    final salt = _generateSalt();
    await updatePassword(
      userId: userId,
      passwordHash: _hash(password, salt),
      passwordSalt: salt,
    );
  }

  Future<void> setActive(int userId, bool isActive) =>
      _updateAccess(userId, active: isActive);

  Future<void> updateRole(int userId, AppRole role) =>
      _updateAccess(userId, role: role);

  Future<void> _updateAccess(int userId, {AppRole? role, bool? active}) async {
    PermissionService.require(Permission.manageSettings);
    final user = await getById(userId);
    if (user == null) throw StateError('الحساب غير موجود.');
    if (userId == PermissionService.currentUser?.id &&
        (active == false || (role != null && role != user.role))) {
      throw StateError('لا يمكن للمدير تعطيل حسابه أو تغيير دوره.');
    }
    if (CloudConfig.enabled) {
      final cloudId = user.cloudUserId;
      if (cloudId == null)
        throw StateError('هذا الحساب ينتظر التجهيز السحابي.');
      await Supabase.instance.client.rpc(
        'manage_account_access',
        params: {
          'target_id': cloudId,
          'requested_role': role?.key,
          'requested_active': active,
        },
      );
      await (await _db).update(
        'users',
        {
          if (role != null) 'role': role.key,
          if (active != null) 'is_active': active ? 1 : 0,
        },
        where: 'id = ?',
        whereArgs: [userId],
      );
      return;
    }
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'users',
        where: 'id = ?',
        whereArgs: [userId],
      );
      if (rows.isEmpty) throw StateError('الحساب غير موجود.');
      final current = AppUser.fromMap(rows.single);
      if (current.isActive &&
          current.role == AppRole.administrator &&
          (!(active ?? true) ||
              (role != null && role != AppRole.administrator))) {
        final others = await txn.query(
          'users',
          columns: ['id'],
          where:
              "role IN ('administrator','admin') AND is_active = 1 AND id <> ?",
          whereArgs: [userId],
          limit: 1,
        );
        if (others.isEmpty)
          throw StateError('لا يمكن تعطيل أو تغيير دور آخر مدير نشط.');
      }
      if (role == AppRole.member &&
          current.memberId == null &&
          current.role != AppRole.member) {
        throw StateError('لا يمكن تعيين دور منتسب لحساب غير مرتبط بمنتسب.');
      }
      await txn.update(
        'users',
        {
          if (role != null) 'role': role.key,
          if (active != null) 'is_active': active ? 1 : 0,
        },
        where: 'id = ?',
        whereArgs: [userId],
      );
    });
  }

  Future<void> issueLocalTemporaryPassword(int userId, String password) async {
    PermissionService.require(Permission.manageSettings);
    if (CloudConfig.enabled) throw StateError('اضبط كلمة المرور من الخادم.');
    if (password.length < 8) throw StateError('يلزم ثمانية أحرف على الأقل.');
    final db = await _db;
    final salt = _generateSalt();
    await db.update(
      'users',
      {
        'password_hash': _hash(password, salt),
        'password_salt': salt,
        'must_change_password': 1,
        'failed_attempts': 0,
        'locked_until': null,
      },
      where: 'id = ?',
      whereArgs: [userId],
    );
  }

  Future<AppUser> createLocalUser({
    required String username,
    required String password,
    required String displayName,
    required AppRole role,
    int? memberId,
    bool mustChangePassword = true,
  }) async {
    PermissionService.require(Permission.manageSettings);
    if (role == AppRole.member && memberId == null) {
      throw StateError('يلزم ربط الحساب بمنتسب.');
    }
    final db = await _db;
    final salt = _generateSalt();
    final id = await db.insert('users', {
      'username': username.trim(),
      'password_hash': _hash(password, salt),
      'password_salt': salt,
      'display_name': displayName.trim(),
      'role': role.key,
      'must_change_password': mustChangePassword ? 1 : 0,
      'failed_attempts': 0,
      'member_id': memberId,
      'is_active': 1,
      'created_at': DateTime.now().toIso8601String(),
    });
    return (await getById(id))!;
  }

  /// يُنشئ أو يُحدِّث نسخة محلية لمستخدم مُصادَق عليه عبر Supabase.
  /// Prefer the cloud identity and verify the local member link before adoption.
  Future<AppUser> cacheCloudUser({
    required String cloudUserId,
    required String username,
    required String displayName,
    required AppRole role,
    int? memberId,
    bool isActive = true,
    bool mustChangePassword = false,
  }) async {
    final db = await _db;
    final id = await db.transaction<int>((txn) async {
      Map<String, Object?>? existing;
      final cloud = await txn.query('users',
          where: 'cloud_user_id = ?', whereArgs: [cloudUserId], limit: 1);
      if (cloud.isNotEmpty) existing = cloud.single;

      if (memberId != null) {
        final local = await txn.query('users',
            where: 'member_id = ?', whereArgs: [memberId], limit: 1);
        if (local.isNotEmpty && local.single['id'] != existing?['id']) {
          if (local.single['cloud_user_id'] != null) {
            throw StateError('تعارض ربط حساب المنتسب.');
          }
          if (existing == null) {
            existing = local.single;
          } else {
            // First sign-in may cache the cloud identity before the member is
            // pulled. Once linked, retire only that member's local placeholder.
            await txn.delete('users',
                where: 'id = ?', whereArgs: [local.single['id']]);
          }
        }
      } else if (existing == null && role != AppRole.member) {
        final staff = await txn.query('users',
            where:
                'username = ? AND cloud_user_id IS NULL AND member_id IS NULL',
            whereArgs: [username],
            limit: 1);
        if (staff.isNotEmpty) existing = staff.single;
      }

      final holder = await txn.query('users',
          where: 'username = ? COLLATE NOCASE',
          whereArgs: [username],
          limit: 1);
      if (holder.isNotEmpty && holder.single['id'] != existing?['id']) {
        if (holder.single['cloud_user_id'] != null ||
            holder.single['role'] != AppRole.member.key) {
          throw StateError('تعارض اسم مستخدم الحساب.');
        }
        // Preserve the unrelated local placeholder and its current access flags;
        // the authoritative username belongs to the cloud-linked account.
        await txn.update(
            'users',
            {
              'username':
                  'pending-member-${holder.single['id']}-${_generateSalt()}',
            },
            where: 'id = ?',
            whereArgs: [holder.single['id']]);
      }

      final values = <String, Object?>{
        'username': username,
        'display_name': displayName,
        'role': role.key,
        'must_change_password': mustChangePassword ? 1 : 0,
        'member_id': memberId,
        'cloud_user_id': cloudUserId,
        'is_active': isActive ? 1 : 0,
      };
      if (existing != null) {
        final localId = existing['id'] as int;
        await txn
            .update('users', values, where: 'id = ?', whereArgs: [localId]);
        return localId;
      }
      final salt = _generateSalt();
      return txn.insert('users', {
        ...values,
        'password_hash': _hash(_generateSalt(), salt),
        'password_salt': salt,
        'failed_attempts': 0,
        'locked_until': null,
        'created_at': DateTime.now().toIso8601String(),
      });
    });
    return (await getById(id))!;
  }

  Future<AppUser?> getByMemberId(int memberId) async {
    final db = await _db;
    final rows = await db.query(
      'users',
      where: 'member_id = ?',
      whereArgs: [memberId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return AppUser.fromMap(rows.first);
  }

  static String _hash(String password, String salt) =>
      sha256.convert(utf8.encode('$salt $password')).toString();

  static String _generateSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// Creates one local placeholder per member, with no usable default password.
  /// Existing role, credentials and disabled state are never overwritten.
  Future<void> ensureMemberAccount({
    required int memberId,
    required String displayName,
    String? guide,
    DatabaseExecutor? executor,
  }) async {
    Future<void> ensure(DatabaseExecutor txn) async {
      final linked = await txn.query(
        'users',
        columns: ['id'],
        where: 'member_id = ?',
        whereArgs: [memberId],
        limit: 1,
      );
      if (linked.isNotEmpty) return;
      final candidate = guide?.trim().toLowerCase() ?? '';
      final candidateIsUsable =
          RegExp(r'^[a-z0-9][a-z0-9._-]{0,44}$').hasMatch(candidate);
      final startingName = candidateIsUsable ? candidate : 'member-$memberId';
      String username = startingName;
      var suffix = 0;
      while ((await txn.query(
        'users',
        columns: ['id'],
        where: 'username = ? COLLATE NOCASE',
        whereArgs: [username],
        limit: 1,
      ))
          .isNotEmpty) {
        suffix++;
        username = 'member-$memberId-$suffix';
      }
      final salt = _generateSalt();
      await txn.insert('users', {
        'username': username,
        'password_hash': _hash(_generateSalt(), salt),
        'password_salt': salt,
        'display_name': displayName,
        'role': AppRole.member.key,
        'must_change_password': 1,
        'failed_attempts': 0,
        'member_id': memberId,
        'created_at': DateTime.now().toIso8601String(),
      });
    }

    if (executor != null) {
      await ensure(executor);
    } else {
      final db = await _db;
      await db.transaction(ensure);
    }
  }

  Future<void> backfillLocalMemberAccounts() async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery('''
        SELECT m.id, m.name, m.guide FROM members m
        LEFT JOIN users u ON u.member_id = m.id
        WHERE u.id IS NULL AND COALESCE(m.is_archived, 0) = 0
      ''');
      for (final row in rows) {
        await ensureMemberAccount(
          executor: txn,
          memberId: row['id'] as int,
          displayName: row['name'] as String,
          guide: row['guide'] as String?,
        );
      }
    });
  }
}
