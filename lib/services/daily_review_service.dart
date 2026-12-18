import '../data/db_helper.dart';
import '../models/daily_review_item.dart';

/// 统一回顾服务：读取任务、答题事务、复查入队/恢复、完成标志。
class DailyReviewService {
  final DbHelper _db;

  DailyReviewService([DbHelper? db]) : _db = db ?? DbHelper.instance;

  /// 当日统一回顾任务（不可归档过滤——回顾范围包含历史记录）。
  Future<List<DailyReviewItem>> itemsOn(String studyDate) async {
    final db = await _db.database;
    final rows = await db.query('daily_review_items',
        where: 'study_date = ?', whereArgs: [studyDate], orderBy: 'word_id ASC');
    return rows.map(DailyReviewItem.fromMap).toList();
  }

  /// 当日全部回顾任务（含已完成），用于每次进入回顾都从今天第一个词开始。
  Future<List<DailyReviewItem>> allItemsOn(String studyDate) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT dri.*
      FROM daily_review_items dri
      LEFT JOIN group_words gw ON gw.word_id = dri.word_id
      LEFT JOIN study_groups sg ON sg.id = gw.group_id
      LEFT JOIN study_sessions ss ON ss.id = sg.session_id
      WHERE dri.study_date = ?
      ORDER BY
        CASE WHEN ss.study_date = dri.study_date THEN 0 ELSE 1 END,
        sg.seq ASC,
        gw.position ASC,
        dri.word_id ASC
    ''', [studyDate]);
    return rows.map(DailyReviewItem.fromMap).toList();
  }

  /// 未完成任务（state != done）
  Future<List<DailyReviewItem>> pendingItemsOn(String studyDate) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT dri.*
      FROM daily_review_items dri
      LEFT JOIN group_words gw ON gw.word_id = dri.word_id
      LEFT JOIN study_groups sg ON sg.id = gw.group_id
      LEFT JOIN study_sessions ss ON ss.id = sg.session_id
      WHERE dri.study_date = ? AND dri.state != 'done'
      ORDER BY
        CASE WHEN ss.study_date = dri.study_date THEN 0 ELSE 1 END,
        sg.seq ASC,
        gw.position ASC,
        dri.word_id ASC
    ''', [studyDate]);
    return rows.map(DailyReviewItem.fromMap).toList();
  }
  /// 首次答题（首次答错 -> retry_pending 且保留 first_result；答对 -> done）。
  Future<DailyReviewItem> answerFirst({
    required String studyDate,
    required int wordId,
    required int result, // QuizResultCode
    required String createdAt,
  }) async {
    await _db.transaction((txn) async {
      final state = result == 2 ? 'retry_pending' : 'done';
      await txn.rawUpdate('''
        INSERT INTO daily_review_items (study_date, word_id, state, first_result, retry_done)
        VALUES (?, ?, ?, ?, 0)
        ON CONFLICT(study_date, word_id) DO UPDATE SET
          state = excluded.state,
          first_result = excluded.first_result
      ''', [studyDate, wordId, state, result]);

      await txn.insert('activity_logs', {
        'word_id': wordId,
        'date': studyDate,
        'type': 'daily_review',
        'result': result,
        'created_at': createdAt,
      });
    });
    return (await pendingItemsOn(studyDate))
        .firstWhere((e) => e.wordId == wordId, orElse: () => _empty(studyDate, wordId));
  }

  /// 复查答题（无论对错置 done、retry_done=1）。
  Future<DailyReviewItem> answerRetry({
    required String studyDate,
    required int wordId,
    required int result,
    required String createdAt,
  }) async {
    await _db.transaction((txn) async {
      await txn.rawUpdate('''
        INSERT INTO daily_review_items (study_date, word_id, state, first_result, retry_done)
        VALUES (?, ?, 'done', ?, 1)
        ON CONFLICT(study_date, word_id) DO UPDATE SET
          state = 'done',
          retry_done = 1
      ''', [studyDate, wordId, result]);

      await txn.insert('activity_logs', {
        'word_id': wordId,
        'date': studyDate,
        'type': 'daily_review',
        'result': result,
        'created_at': createdAt,
      });
    });
    return (await pendingItemsOn(studyDate))
        .firstWhere((e) => e.wordId == wordId, orElse: () => _empty(studyDate, wordId));
  }

  DailyReviewItem _empty(String studyDate, int wordId) =>
      DailyReviewItem(studyDate: studyDate, wordId: wordId, state: 'done');

  /// 当日回顾是否全部完成 & 计划全部完成 -> 设置 review_done/all_done。
  Future<void> finalizeIfComplete(String studyDate) async {
    final pending = await pendingItemsOn(studyDate);
    if (pending.isNotEmpty) return;

    final db = await _db.database;
    final dayRows = await db.query('daily_learning_days',
        columns: ['all_groups_done'], where: 'study_date = ?', whereArgs: [studyDate], limit: 1);
    final allGroupsDone = dayRows.isEmpty ? 0 : (dayRows.first['all_groups_done'] as int? ?? 0);
    final now = DateTime.now().toIso8601String();

    await _db.transaction((txn) async {
      await txn.rawUpdate('''
        UPDATE daily_learning_days SET
          review_done = 1,
          all_done = CASE WHEN all_groups_done = 1 THEN 1 ELSE 0 END,
          updated_at = ?
        WHERE study_date = ?
      ''', [now, studyDate]);
      await txn.rawUpdate('UPDATE daily_stats SET all_done = ? WHERE date = ?',
          [allGroupsDone, studyDate]);
    });
  }

  /// 追加组完成后重新锁定（由 StudyService.appendGroups 调用的 _resetCompletionFlags 处理）。
  Future<void> unlockForAppend(String studyDate) async {
    await _db.transaction((txn) async {
      await txn.rawUpdate('''
        UPDATE daily_learning_days
        SET all_groups_done = 0, review_done = 0, all_done = 0
        WHERE study_date = ?
      ''', [studyDate]);
      await txn.rawUpdate('UPDATE daily_stats SET all_done = 0 WHERE date = ?', [studyDate]);
    });
  }
}