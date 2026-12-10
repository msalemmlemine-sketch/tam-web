import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/database/app_database.dart';
import 'cloud_config.dart';
import 'sync_outbox.dart';

class BackupResult {
  final bool success;
  final String? filePath;
  final String? error;
  const BackupResult({required this.success, this.filePath, this.error});
}

class BackupService {
  static final _magic = utf8.encode('TAMBACKUP1\n');
  static const _maxBytes = 128 * 1024 * 1024;
  static const _sqliteMagic = 'SQLite format 3\u0000';
  static bool _restoring = false;

  static Uint8List _crypt(bool encrypt, String password, Uint8List salt,
      Uint8List nonce, Uint8List input) {
    final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, 600000, 32));
    final key = kdf.process(Uint8List.fromList(utf8.encode(password)));
    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
            encrypt,
            AEADParameters(
                KeyParameter(key), 128, nonce, Uint8List.fromList(_magic)));
      return cipher.process(input);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  Future<bool> isEncrypted(String path) async {
    final f = await File(path).open();
    try {
      return _same(await f.read(_magic.length), _magic);
    } finally {
      await f.close();
    }
  }

  static bool _same(List<int> a, List<int> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => i).every((i) => a[i] == b[i]);

  Future<void> _snapshot(Database db, String target) async {
    try {
      await db.execute('VACUUM INTO ?', [target]);
    } on DatabaseException {
      // Android versions shipping SQLite < 3.27 lack VACUUM INTO. An
      // exclusive transaction can safely freeze the main file only in
      // rollback-journal mode; refuse to copy a live WAL database.
      final partial = File(target);
      if (await partial.exists()) await partial.delete();
      await db.transaction((txn) async {
        final mode =
            (await txn.rawQuery('PRAGMA journal_mode')).single.values.single;
        if (mode != 'delete' && mode != 'truncate' && mode != 'persist') {
          throw StateError('Unsupported SQLite journal mode');
        }
        await File(db.path).copy(target);
      }, exclusive: true);
    }
  }

  Future<BackupResult> createBackup({required String password}) async {
    Directory? scratch;
    try {
      if (_restoring) throw StateError('تجري استعادة أخرى.');
      if (password.trim().length < 12) {
        throw StateError('اختر عبارة مرور من 12 حرفًا على الأقل.');
      }
      final root = await getTemporaryDirectory();
      scratch = await root.createTemp('tam-snapshot-');
      final snapshot = p.join(scratch.path, 'snapshot.db');
      final db = await AppDatabase.instance.database;
      await _snapshot(db, snapshot);
      final backup = File(p.join(root.path,
          'TAM_backup_${DateTime.now().microsecondsSinceEpoch}.tambak'));
      final input = File(snapshot);
      if (await input.length() > _maxBytes)
        throw StateError('النسخة أكبر من الحد المدعوم.');
      final rng = Random.secure();
      Uint8List randomBytes(int count) =>
          Uint8List.fromList(List.generate(count, (_) => rng.nextInt(256)));
      final salt = randomBytes(16);
      final nonce = randomBytes(12);
      final plain = await input.readAsBytes();
      final payload =
          await Isolate.run(() => _crypt(true, password, salt, nonce, plain));
      final out = await backup.open(mode: FileMode.write);
      try {
        await out.writeFrom(_magic);
        await out.writeFrom(salt);
        await out.writeFrom(nonce);
        await out.writeFrom(payload);
        await out.flush();
      } finally {
        await out.close();
      }
      return BackupResult(success: true, filePath: backup.path);
    } catch (_) {
      return const BackupResult(
          success: false,
          error:
              'تعذّر إنشاء نسخة سليمة. تحقق من عبارة المرور والمساحة المتاحة.');
    } finally {
      if (scratch != null) await scratch.delete(recursive: true);
    }
  }

  Future<bool> isValidSqliteFile(String path) async {
    try {
      final f = await File(path).open();
      try {
        return String.fromCharCodes(await f.read(16)) == _sqliteMagic;
      } finally {
        await f.close();
      }
    } catch (_) {
      return false;
    }
  }

  Future<int> fileSizeBytes(String path) => File(path).length();

  Future<bool> _verify(String path) async {
    if (!await isValidSqliteFile(path)) return false;
    final db = await databaseFactory.openDatabase(path,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
    try {
      final check = await db.rawQuery('PRAGMA integrity_check');
      final version =
          Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version'));
      final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('members','users','subscription_payments')");
      return check.length == 1 &&
          check.first.values.single == 'ok' &&
          version != null &&
          version > 0 &&
          version <= AppDatabase.schemaVersion &&
          tables.length == 3;
    } finally {
      await db.close();
    }
  }

  Future<BackupResult> restoreBackup(String sourcePath,
      {String? password}) async {
    if (_restoring)
      return const BackupResult(success: false, error: 'تجري استعادة أخرى.');
    _restoring = true;
    Directory? scratch;
    File? rollback;
    String? dbPath;
    bool replaced = false;
    bool closed = false;
    try {
      final path = await AppDatabase.instance.databaseFilePath();
      dbPath = path;
      scratch = await Directory(p.dirname(path)).createTemp('.tam-restore-');
      final staged = File(p.join(scratch.path, 'new.db'));
      final input = File(sourcePath);
      if (await input.length() > _maxBytes + 64) throw const FormatException();
      if (await isEncrypted(sourcePath)) {
        if (password == null) throw const FormatException();
        final bytes = await input.readAsBytes();
        final i = _magic.length;
        if (bytes.length < i + 44) throw const FormatException();
        final salt = Uint8List.sublistView(bytes, i, i + 16);
        final nonce = Uint8List.sublistView(bytes, i + 16, i + 28);
        final payload = Uint8List.sublistView(bytes, i + 28);
        final plain = await Isolate.run(
            () => _crypt(false, password, salt, nonce, payload));
        await staged.writeAsBytes(plain, flush: true);
      } else {
        await input.copy(staged.path);
      }
      if (!await _verify(staged.path)) throw const FormatException();

      if (CloudConfig.enabled &&
          (await const SyncOutbox().pending(limit: 1)).isNotEmpty) {
        return const BackupResult(
            success: false,
            error: 'توجد تغييرات غير متزامنة. زامنها قبل استعادة نسخة قديمة.');
      }

      await AppDatabase.instance.close();
      closed = true;
      // Closing the app's owned connection checkpoints SQLite WAL before replacement.
      // Abort rather than risk applying any leftover journal to a different database.
      for (final suffix in ['-wal', '-shm', '-journal']) {
        if (await File('$path$suffix').exists())
          throw StateError('SQLite busy');
      }
      rollback = await File(path).copy(p.join(scratch.path, 'rollback.db'));
      await staged.rename(path);
      replaced = true;
      await AppDatabase.instance.reopen();
      await const SyncOutbox().clearPendingAndRequireFullResync();
      await rollback.delete();
      return BackupResult(success: true, filePath: path);
    } catch (_) {
      if (replaced &&
          rollback != null &&
          await rollback.exists() &&
          dbPath != null) {
        try {
          await AppDatabase.instance.close();
          for (final suffix in ['-wal', '-shm', '-journal']) {
            final stale = File('$dbPath$suffix');
            if (await stale.exists()) await stale.delete();
          }
          await rollback.rename(dbPath);
        } catch (_) {
          // Preserve the safety copy rather than deleting it on rollback failure.
          scratch = null;
        }
      }
      try {
        if (closed) await AppDatabase.instance.reopen();
      } catch (_) {}
      return const BackupResult(
          success: false,
          error:
              'لم تُستعد النسخة. تحقق من سلامة الملف وعبارة المرور وتوافق الإصدار.');
    } finally {
      _restoring = false;
      if (scratch != null) await scratch.delete(recursive: true);
    }
  }
}
