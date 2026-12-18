import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import '../data/db_helper.dart';

/// 远程 JSON 备份/恢复（merge|replace）。
class JsonBackupService {
  final DbHelper _dbHelper;

  JsonBackupService({DbHelper? db}) : _dbHelper = db ?? DbHelper.instance;

  static const sections = <String>[
    'books',
    'words',
    'word_defs',
    'word_progress',
    'study_sessions',
    'study_groups',
    'group_words',
    'group_quiz_attempts',
    'daily_learning_days',
    'daily_review_items',
    'activity_logs',
    'daily_reviewed_words',
    'daily_stats',
    'app_settings',
  ];

  /// 导出 JSON 备份对象。
  Future<Map<String, dynamic>> exportJson() async {
    final db = await _dbHelper.database;
    final sqliteMaster = await _dbOrderedSections(db);

    final data = <String, dynamic>{};
    for (final section in sqliteMaster.entries) {
      final rows = section.value.map((r) => Map<String, dynamic>.from(r)).toList();
      final normalized = _sorted(rows);
      final jsonBytes = utf8.encode(const JsonEncoder().convert(normalized));
      data[section.key] = {
        'count': normalized.length,
        'sha256': sha256.convert(jsonBytes).toString(),
        'rows': normalized,
      };
    }

    return {
      'meta': {
        'app': 'a4_words',
        'format_version': '1.0',
        'schema_version': DbHelper.schemaVersion,
        'exported_at': DateTime.now().toIso8601String(),
      },
      'sections': data,
    };
  }

  Future<Map<String, List<Map<String, dynamic>>>> _dbOrderedSections(Database db) async {
    final result = <String, List<Map<String, dynamic>>>{};
    for (final s in sections) {
      final rows = await db.query(s);
      result[s] = rows.map((r) => Map<String, dynamic>.from(r)).toList();
    }
    return result;
  }

  List<Map<String, dynamic>> _sorted(List<Map<String, dynamic>> rows) {
    // 保持数据库原顺序即可（sqflite query 返回稳定顺序）
    return rows;
  }

  /// 解析备份文件并校验 checksum/必需 section。
  Future<Map<String, dynamic>> parseBackup(String jsonText) async {
    final obj = jsonDecode(jsonText);
    if (obj is! Map<String, dynamic>) throw const FormatException('backup root must be object');
    final sec = obj['sections'];
    if (sec is! Map<String, dynamic>) throw const FormatException('sections missing');

    for (final s in sections) {
      final section = sec[s];
      if (section is! Map<String, dynamic>) throw FormatException('section $s missing');
      final rows = section['rows'];
      if (rows is! List) throw FormatException('section $s rows not list');
      final expected = section['sha256'] as String;
      final byteStr = const JsonEncoder().convert(rows);
      final actual = sha256.convert(utf8.encode(byteStr)).toString();
      if (actual != expected) {
        throw StateError('section $s sha256 mismatch');
      }
    }
    return obj;
  }

  /// 恢复。mode: merge | replace。返回报告。
  Future<Map<String, dynamic>> restore({
    required String jsonText,
    required String mode,
  }) async {
    final obj = await parseBackup(jsonText);
    final sec = obj['sections'] as Map<String, dynamic>;

    if (mode == 'replace') {
      await _replaceAll(sec);
      return {'mode': 'replace', 'success': true};
    }
    return _merge(sec);
  }

  Future<void> _replaceAll(Map<String, dynamic> sec) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      // 按依赖顺序清空（子表先删）
      final reverse = sections.reversed.toList();
      for (final s in reverse) {
        await txn.delete(s);
      }
      // 按顺序回填
      for (final s in sections) {
        final rows = (sec[s]!['rows'] as List);
        for (final r in rows) {
          await txn.insert(s, Map<String, dynamic>.from(r as Map));
        }
      }
      final fc = await txn.rawQuery('PRAGMA foreign_key_check');
      if (fc.isNotEmpty) {
        throw StateError('replace violates foreign keys: ${fc.length}');
      }
    });
  }

  /// merge 语义逐 section 落地。
  Future<Map<String, dynamic>> _merge(Map<String, dynamic> sec) async {
    final db = await _dbHelper.database;
    final report = <String, int>{};
    for (final s in sections) {
      report['$s.added'] = 0;
      report['$s.skipped'] = 0;
      report['$s.failed'] = 0;
    }

    await db.transaction((txn) async {
      // 1. books：name 精确匹配复用
      final books = (sec['books']!['rows'] as List);
      final bookIdMap = <String, int>{}; // 旧 id -> 新 id（含新增）
      final insertedBookIdMap = <int, int>{}; // 备份 id -> 本地 id（新增的）
      final bookNameId = await _bookNameMap(txn);
      for (final r in books) {
        final name = (r as Map)['name'] as String;
        final oldId = r['id'] as int;
        final existing = bookNameId[name];
        if (existing != null) {
          bookIdMap[oldId.toString()] = existing;
          report['books.skipped'] = report['books.skipped']! + 1;
          continue;
        }
        final newId = await txn.insert('books', _minBook(Map<String, dynamic>.from(r)));
        bookIdMap[oldId.toString()] = newId;
        insertedBookIdMap[oldId] = newId;
        report['books.added'] = report['books.added']! + 1;
      }

      // 2. words：按 word_norm 匹配；已有跳过；新增记录新 id 映射
      final words = (sec['words']!['rows'] as List);
      final normMap = <String, Map<String, dynamic>>{}; // 'bookId:norm' -> row
      for (final r in words) {
        final m = Map<String, dynamic>.from(r as Map);
        final book = bookIdMap[m['book_id'].toString()];
        if (book == null) {
          report['words.failed'] = report['words.failed']! + 1;
          continue;
        }
        final key = '$book:${m['word_norm'] ?? ''}';
        normMap[key] = m;
      }
      // 实际插入
      final wordIdMap = <String, int>{};
      for (final entry in normMap.entries) {
        final oldId = entry.value['id'] as int;
        final bookId = bookIdMap[entry.value['book_id'].toString()]!;
        final norm = entry.value['word_norm'] as String? ?? '';
        // 查重
        final dup = await txn.query('words',
            columns: ['id'], where: 'book_id = ? AND word_norm = ?',
            whereArgs: [bookId, norm], limit: 1);
        if (dup.isNotEmpty) {
          wordIdMap[oldId.toString()] = dup.first['id'] as int;
          report['words.skipped'] = report['words.skipped']! + 1;
          continue;
        }
        final newId = await txn.insert('words', _withBookId(entry.value, bookId));
        wordIdMap[oldId.toString()] = newId;
        report['words.added'] = report['words.added']! + 1;
      }

      // 3. word_defs：仅归入新增词
      final defs = (sec['word_defs']!['rows'] as List);
      for (final r in defs) {
        final m = Map<String, dynamic>.from(r as Map);
        final newWordId = wordIdMap[m['word_id'].toString()];
        if (newWordId == null) continue;
        await txn.insert('word_defs', {...m, 'id': null, 'word_id': newWordId});
        report['word_defs.added'] = report['word_defs.added']! + 1;
      }

      // 4. word_progress：仅补新增词
      final progs = (sec['word_progress']!['rows'] as List);
      for (final r in progs) {
        final m = Map<String, dynamic>.from(r as Map);
        final newWordId = wordIdMap[m['word_id'].toString()];
        if (newWordId == null) continue;
        final exists = await txn.query('word_progress',
            columns: ['word_id'], where: 'word_id = ?', whereArgs: [newWordId], limit: 1);
        if (exists.isNotEmpty) continue;
        await txn.insert('word_progress', {...m, 'word_id': newWordId});
        report['word_progress.added'] = report['word_progress.added']! + 1;
      }

      // 5+ 会话类：仅当所有词均映射成功（merge 语义可跳过）
      await _mergeStaticTables(txn, sec, report);
    });

    return report;
  }

  /// 其余稳定/静态 section：只在无冲突时补入
  Future<void> _mergeStaticTables(
      Transaction txn, Map<String, dynamic> sec, Map<String, int> report) async {
    // app_settings 仅补键
    final settings = (sec['app_settings']!['rows'] as List);
    for (final r in settings) {
      final m = Map<String, dynamic>.from(r as Map);
      final exists = await txn.query('app_settings',
          columns: ['key'], where: 'key = ?', whereArgs: [m['key']], limit: 1);
      if (exists.isNotEmpty) {
        report['app_settings.skipped'] = report['app_settings.skipped']! + 1;
        continue;
      }
      await txn.insert('app_settings', m);
      report['app_settings.added'] = report['app_settings.added']! + 1;
    }

    // daily_stats 仅补不存在日期
    final stats = (sec['daily_stats']!['rows'] as List);
    for (final r in stats) {
      final m = Map<String, dynamic>.from(r as Map);
      final exists = await txn.query('daily_stats',
          columns: ['date'], where: 'date = ?', whereArgs: [m['date']], limit: 1);
      if (exists.isNotEmpty) {
        report['daily_stats.skipped'] = report['daily_stats.skipped']! + 1;
        continue;
      }
      await txn.insert('daily_stats', m);
      report['daily_stats.added'] = report['daily_stats.added']! + 1;
    }

    // daily_learning_days 仅补不存在日期
    final days = (sec['daily_learning_days']!['rows'] as List);
    for (final r in days) {
      final m = Map<String, dynamic>.from(r as Map);
      final exists = await txn.query('daily_learning_days',
          columns: ['study_date'], where: 'study_date = ?', whereArgs: [m['study_date']], limit: 1);
      if (exists.isNotEmpty) {
        report['daily_learning_days.skipped'] = report['daily_learning_days.skipped']! + 1;
        continue;
      }
      await txn.insert('daily_learning_days', m);
      report['daily_learning_days.added'] = report['daily_learning_days.added']! + 1;
    }

    // daily_review_items 仅补不存在 (study_date, word_id)
    final items = (sec['daily_review_items']!['rows'] as List);
    for (final r in items) {
      final m = Map<String, dynamic>.from(r as Map);
      final exists = await txn.query('daily_review_items',
          columns: ['study_date'],
          where: 'study_date = ? AND word_id = ?',
          whereArgs: [m['study_date'], m['word_id']], limit: 1);
      if (exists.isNotEmpty) {
        report['daily_review_items.skipped'] = report['daily_review_items.skipped']! + 1;
        continue;
      }
      await txn.insert('daily_review_items', m);
      report['daily_review_items.added'] = report['daily_review_items.added']! + 1;
    }

    // daily_reviewed_words 仅补不存在
    final rw = (sec['daily_reviewed_words']!['rows'] as List);
    for (final r in rw) {
      final m = Map<String, dynamic>.from(r as Map);
      final exists = await txn.query('daily_reviewed_words',
          columns: ['date'], where: 'date = ? AND word_id = ?',
          whereArgs: [m['date'], m['word_id']], limit: 1);
      if (exists.isNotEmpty) {
        report['daily_reviewed_words.skipped'] = report['daily_reviewed_words.skipped']! + 1;
        continue;
      }
      await txn.insert('daily_reviewed_words', m);
      report['daily_reviewed_words.added'] = report['daily_reviewed_words.added']! + 1;
    }

    // 会话/组/组词/小测：需要完整词映射，这里保守跳过（外部报告失败）
    for (final t in ['study_sessions', 'study_groups', 'group_words', 'group_quiz_attempts']) {
      final rows = (sec[t]!['rows'] as List);
      if (rows.isNotEmpty) {
        report['$t.skipped'] = rows.length;
      }
    }
  }

  Map<String, dynamic> _minBook(Map<String, dynamic> r) => {
        'name': r['name'],
        'description': r['description'],
        'src_format': r['src_format'],
        'raw_json': r['raw_json'],
        'imported_at': r['imported_at'],
        'archived': r['archived'] ?? 0,
      };

  Map<String, dynamic> _withBookId(Map<String, dynamic> m, int bookId) {
    final copy = Map<String, dynamic>.from(m);
    copy.remove('id');
    copy['book_id'] = bookId;
    return copy;
  }

  Future<Map<String, int>> _bookNameMap(Transaction txn) async {
    final rows = await txn.query('books', columns: ['id', 'name']);
    return {for (final r in rows) r['name'] as String: r['id'] as int};
  }
}