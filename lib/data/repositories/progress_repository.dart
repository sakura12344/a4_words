import '../../models/word_progress.dart';
import '../db_helper.dart';

class ProgressRepository {
  final DbHelper _dbHelper;

  ProgressRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<WordProgress?> find(int wordId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('word_progress',
        where: 'word_id = ?', whereArgs: [wordId], limit: 1);
    if (rows.isEmpty) return null;
    return WordProgress.fromMap(rows.first);
  }

  Future<List<WordProgress>> findMany(List<int> wordIds) async {
    if (wordIds.isEmpty) return [];
    final db = await _dbHelper.database;
    final marks = List.filled(wordIds.length, '?').join(',');
    final rows = await db.query('word_progress',
        where: 'word_id IN ($marks)', whereArgs: wordIds);
    return rows.map(WordProgress.fromMap).toList();
  }

  Future<int> insert(WordProgress p) async {
    final db = await _dbHelper.database;
    return db.insert('word_progress', p.toMap());
  }

  Future<int> update(WordProgress p) async {
    final db = await _dbHelper.database;
    return db.update('word_progress', p.toMap(),
        where: 'word_id = ?', whereArgs: [p.wordId]);
  }

  /// status=3 已毕业词总数（默认只统计未归档词库）
  Future<int> masteredCount({bool excludeArchived = true}) async {
    final db = await _dbHelper.database;
    if (excludeArchived) {
      final rows = await db.rawQuery('''
        SELECT COUNT(*) c FROM word_progress wp
        JOIN words w ON w.id = wp.word_id
        JOIN books b ON b.id = w.book_id
        WHERE wp.status = 3 AND b.archived = 0
      ''');
      return rows.first['c'] as int;
    }
    final rows = await db.rawQuery('SELECT COUNT(*) c FROM word_progress WHERE status = 3');
    return rows.first['c'] as int;
  }

  /// 到期/逾期查询（统一归档过滤）：next_review_date <= today 且 status in (1,2)
  Future<List<WordProgress>> dueList(String today, {String? upTo}) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT wp.*
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date IS NOT NULL
        AND wp.next_review_date <= ?
        AND (? IS NULL OR wp.next_review_date >= ?)
      ORDER BY CASE WHEN wp.next_review_date < ? THEN 0 ELSE 1 END,
               (CASE WHEN wp.next_review_date < ? THEN 0 ELSE 1 END) * 1,
               wp.next_review_date ASC, wp.word_id ASC
    ''', [today, upTo, upTo, today, today]);
    return rows.map(WordProgress.fromMap).toList();
  }

  /// 今日到期：next_review_date = today
  Future<List<WordProgress>> dueToday(String today) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT wp.*
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date = ?
      ORDER BY wp.word_id ASC
    ''', [today]);
    return rows.map(WordProgress.fromMap).toList();
  }

  /// 逾期：next_review_date < today，按逾期天数从大到小排序
  Future<List<WordProgress>> overdueList(String today) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT wp.*, (julianday(?) - julianday(wp.next_review_date)) AS overdue_days
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date IS NOT NULL
        AND wp.next_review_date < ?
      ORDER BY overdue_days DESC, wp.next_review_date ASC, wp.word_id ASC
    ''', [today, today]);
    return rows.map(WordProgress.fromMap).toList();
  }

  /// 今日新学计数（用于首页展示，统一归档过滤）
  Future<List<Map<String, dynamic>>> todayNewLearned(String today) async {
    final db = await _dbHelper.database;
    return db.rawQuery('''
      SELECT COUNT(*) c FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0 AND wp.first_learned_date = ?
    ''', [today]);
  }

  /// 无条件计数（统计展示不带归档过滤的是历史快照，但学习态过滤仍需）
  Future<int> countByStatus(int status, {bool excludeArchived = true}) async {
    final db = await _dbHelper.database;
    if (excludeArchived) {
      final rows = await db.rawQuery('''
        SELECT COUNT(*) c FROM word_progress wp
        JOIN words w ON w.id = wp.word_id
        JOIN books b ON b.id = w.book_id
        WHERE wp.status = ? AND b.archived = 0
      ''', [status]);
      return rows.first['c'] as int;
    }
    final rows = await db.rawQuery('SELECT COUNT(*) c FROM word_progress WHERE status = ?', [status]);
    return rows.first['c'] as int;
  }
}