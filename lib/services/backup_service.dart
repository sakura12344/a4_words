import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../data/db_helper.dart';
import '../utils/date_utils.dart';

/// 备份清单结构
class BackupManifest {
  final String appId;
  final String appVersion;
  final int schemaVersion;
  final String exportedAt;
  final String databaseFileName;
  final String databaseSha256;

  const BackupManifest({
    required this.appId,
    required this.appVersion,
    required this.schemaVersion,
    required this.exportedAt,
    required this.databaseFileName,
    required this.databaseSha256,
  });

  Map<String, dynamic> toJson() => {
        'app_id': appId,
        'app_version': appVersion,
        'schema_version': schemaVersion,
        'exported_at': exportedAt,
        'database_file_name': databaseFileName,
        'database_sha256': databaseSha256,
      };

  static BackupManifest fromJson(Map<String, dynamic> map) {
    return BackupManifest(
      appId: map['app_id'] as String,
      appVersion: map['app_version'] as String? ?? '',
      schemaVersion: (map['schema_version'] as num?)?.toInt() ?? 0,
      exportedAt: map['exported_at'] as String? ?? '',
      databaseFileName: map['database_file_name'] as String,
      databaseSha256: map['database_sha256'] as String,
    );
  }
}

/// 备份结果
class BackupResult {
  final String dbPath; // 快照文件路径
  final String manifestPath;
  final BackupManifest manifest;

  const BackupResult({
    required this.dbPath,
    required this.manifestPath,
    required this.manifest,
  });
}

/// 数据库备份/恢复服务：VACUUM INTO 快照、完整性校验、staging 恢复回滚。
class BackupService {
  final DbHelper _dbHelper;
  final String appId;
  final String appVersion;

  BackupService({DbHelper? db, this.appId = 'a4_words', this.appVersion = '1.0.0'})
      : _dbHelper = db ?? DbHelper.instance;

  static const supportedSchemaVersions = [2, 3];

  /// 首选 VACUUM INTO 备份。
  Future<BackupResult> backup({String? targetDirectory}) async {
    final db = await _dbHelper.database;
    final dir = targetDirectory ?? Directory.systemTemp.path;
    final outDir = await _ensureDir(dir);
    final baseName = 'a4_words_backup_${DateUtils.format(DateTime.now())}_${DateTime.now().millisecondsSinceEpoch}';
    final dbPathCandidate = p.join(outDir.path, '$baseName.db');

    // 快照目标路径必须不存在
    if (await File(dbPathCandidate).exists()) {
      await File(dbPathCandidate).delete();
    }

    final escaped = dbPathCandidate.replaceAll("'", "''");
    // 在锁内暂停新写入并生成一致性快照
    await db.execute('''VACUUM INTO '$escaped' ''');

    final snapshot = File(dbPathCandidate);
    if (!await snapshot.exists()) {
      throw StateError('VACUUM INTO produced no file');
    }

    // 检查完整性
    final check = await _integrityOf(dbPathCandidate);
    if (check != 'ok') {
      await snapshot.delete();
      throw StateError('snapshot integrity_check failed: $check');
    }

    // SHA-256
    final sha = await _sha256Of(snapshot);

    // 外部 manifest
    final manifest = BackupManifest(
      appId: appId,
      appVersion: appVersion,
      schemaVersion: DbHelper.schemaVersion,
      exportedAt: DateTime.now().toIso8601String(),
      databaseFileName: p.basename(dbPathCandidate),
      databaseSha256: sha,
    );
    final manifestPath = p.join(outDir.path, '$baseName.manifest.json');
    await File(manifestPath).writeAsString(_encodeJson(manifest.toJson()));

    return BackupResult(
      dbPath: dbPathCandidate,
      manifestPath: manifestPath,
      manifest: manifest,
    );
  }

  Future<Directory> _ensureDir(String path) async {
    if (await Directory(path).exists()) return Directory(path);
    return Directory(path).create(recursive: true);
  }

  /// 恢复：staging 校验 -> 原子切换 -> 回滚保护。
  Future<void> restore({required String backupFilePath, BackupManifest? manifest}) async {
    // 0. 自动备份当前数据库，成功后才继续
    final safePath = Directory.systemTemp.path;
    await backup(targetDirectory: safePath);

    final finalDbDir = await _databaseDir();
    final stagingPath = p.join((await _ensureDir(finalDbDir.path)).path,
        'restore_staging_${DateTime.now().millisecondsSinceEpoch}.db');
    final bakPath = p.join(finalDbDir.path, 'a4_words.bak.db');

    try {
      // 1. 复制到 staging
      await File(backupFilePath).copy(stagingPath);

      // 2. 校验 manifest SHA-256（若提供）
      if (manifest != null) {
        final sha = await _sha256Of(File(backupFilePath));
        if (sha != manifest.databaseSha256) {
          throw StateError('manifest SHA-256 mismatch');
        }
      }

      // 3. 只读打开 staging 全量校验
      await _validateStaging(stagingPath);

      // 4. 若版本较旧，先升级 staging 副本
      await _upgradeStagingIfNeeded(stagingPath);

      // 5. 关闭所有连接
      await _dbHelper.close();

      // 6. 清理 sidecar
      await _deleteSidecars(finalDbDir);

      // 7. 切换：原主库改名 .bak，staging 改名为主库（同目录原子）
      final mainPath = _mainDbPath(finalDbDir);
      if (await File(mainPath).exists()) {
        await File(mainPath).rename(bakPath);
      }
      await File(stagingPath).rename(mainPath);

      // 8. 重新打开并验证
      try {
        final db = await _dbHelper.database;
        final fkRow = await db.rawQuery('PRAGMA foreign_keys');
        final fkOn = fkRow.isNotEmpty ? (fkRow.first.values.first as int? ?? 0) == 1 : false;
        if (!fkOn) throw StateError('foreign_keys not on after restore');
        final ic = await _integrityOf(mainPath);
        if (ic != 'ok') throw StateError('post-restore integrity failed: $ic');
        final fc = await _foreignKeyCheck(mainPath);
        if (fc.isNotEmpty) throw StateError('post-restore foreign_key_check failed: $fc');
        await _smokeTest(db);
      } catch (e) {
        // 9. 回滚
        _dbHelper.reset();
        await _deleteSidecars(finalDbDir);
        if (await File(bakPath).exists()) {
          try { await File(mainPath).delete(); } catch (_) {}
          await File(bakPath).rename(mainPath);
        }
        _dbHelper.reset();
        // 重新打开验证原始库
        final db = await _dbHelper.database;
        if ((await _integrityOf(mainPath)) != 'ok') {
          throw StateError('rollback failed: original db corrupted: $e');
        }
        await db.rawQuery('SELECT COUNT(*) FROM sqlite_master');
        rethrow;
      }

      // 10. 成功删除 .bak
      final b = File(bakPath);
      if (await b.exists()) {
        await b.delete();
      }

      _dbHelper.reset();
    } catch (e) {
      // 统一失败清理
      _dbHelper.reset();
      await _safeDelete(stagingPath);
      rethrow;
    }
  }

  Future<String> _integrityOf(String path) async {
    final db = await _dbHelper.openReadOnly(path);
    try {
      final rows = await db.rawQuery('PRAGMA integrity_check');
      return rows.first.values.first as String;
    } finally {
      await db.close();
    }
  }

  Future<List<Map<String, dynamic>>> _foreignKeyCheck(String path) async {
    final db = await _dbHelper.openReadOnly(path);
    try {
      // foreign_keys pragma is per-connection; foreign_key_check runs regardless
      return await db.rawQuery('PRAGMA foreign_key_check');
    } finally {
      await db.close();
    }
  }

  Future<void> _validateStaging(String stagingPath) async {
    final ic = await _integrityOf(stagingPath);
    if (ic != 'ok') throw StateError('staging integrity_check failed: $ic');

    final db = await _dbHelper.openReadOnly(stagingPath);
    try {
      final verRows = await db.rawQuery('PRAGMA user_version');
      final ver = verRows.isEmpty ? 0 : (verRows.first.values.first as int? ?? 0);
      if (!supportedSchemaVersions.contains(ver)) {
        throw StateError('unsupported schema version: $ver');
      }

      final tables = <String>{};
      final rows = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'");
      for (final r in rows) {
        tables.add(r['name'] as String);
      }
      for (final t in SchemaValidator.requiredTables) {
        if (!tables.contains(t)) throw StateError('missing required table: $t');
      }

      final fc = await _foreignKeyCheck(stagingPath);
      if (fc.isNotEmpty) {
        throw StateError('staging foreign_key_check failed: ${fc.length} violations');
      }
    } finally {
      await db.close();
    }
  }

  Future<void> _upgradeStagingIfNeeded(String stagingPath) async {
    final db = await _dbHelper.openReadOnly(stagingPath);
    var ver = 0;
    try {
      final rows = await db.rawQuery('PRAGMA user_version');
      ver = rows.isEmpty ? 0 : (rows.first.values.first as int? ?? 0);
    } finally {
      await db.close();
    }
    if (ver >= DbHelper.schemaVersion) return;

    // 以可写方式打开 staging 触发 onUpgrade，然后再次完整校验
    final upgradeDb = await _dbHelper.openAt(stagingPath, targetVersion: DbHelper.schemaVersion);
    try {
      final rows = await upgradeDb.rawQuery('PRAGMA user_version');
      if ((rows.first.values.first as int? ?? 0) != DbHelper.schemaVersion) {
        throw StateError('staging upgrade failed');
      }
    } finally {
      await upgradeDb.close();
    }
    await _validateStaging(stagingPath);
  }

  Future<Directory> _databaseDir() async {
    final base = await getDatabasesPath();
    return Directory(base);
  }

  String _mainDbPath(Directory dir) => p.join(dir.path, DbHelper.dbFileName);

  Future<List<File>> _sidecars(Directory dir) async {
    final name = DbHelper.dbFileName;
    final result = <File>[];
    for (final suffix in ['-wal', '-shm']) {
      final f = File(p.join(dir.path, '$name$suffix'));
      if (await f.exists()) result.add(f);
    }
    return result;
  }

  Future<void> _deleteSidecars(Directory dir) async {
    for (final f in await _sidecars(dir)) {
      await _safeDelete(f.path);
    }
  }

  Future<void> _smokeTest(Database db) async {
    for (final t in SchemaValidator.requiredTables) {
      final rows = await db.rawQuery('SELECT COUNT(*) c FROM $t');
      if (rows.isEmpty) throw StateError('smoke test failed on $t');
    }
  }

  Future<String> _sha256Of(File file) async {
    final bytes = await file.readAsBytes();
    return sha256.convert(bytes).toString();
  }

  Future<void> _safeDelete(String path) async {
    final f = File(path);
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  String _encodeJson(Map<String, dynamic> map) =>
      const JsonEncoder.withIndent('  ').convert(map);
}