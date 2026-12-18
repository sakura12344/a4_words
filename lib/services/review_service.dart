import 'package:sqflite/sqflite.dart';
import '../data/db_helper.dart';
import '../data/repositories/progress_repository.dart';
import '../models/word.dart';
import '../models/word_progress.dart';
import 'schedule_service.dart';

/// 正式复习结果封装
class ReviewOutcome {
  final Word word;
  final WordProgress progress;
  final ReviewResult eval;
  final String today;
  final bool countedReviewed; // daily_reviewed_words 是否新插入（统计仅此 +1）

  const ReviewOutcome({
    required this.word,
    required this.progress,
    required this.eval,
    required this.today,
    required this.countedReviewed,
  });
}

/// 正式复习服务：due 查询（归档过滤）、答题事务。
class ReviewService {
  final DbHelper _db;
  ReviewService([DbHelper? db, ProgressRepository? progress])
      : _db = db ?? DbHelper.instance;

  /// 今日到期 + 逾期合并清单（统一归档过滤），今日到期在前逾期在后。
  Future<List<Map<String, dynamic>>> dueReviewWords(String today) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT w.*,
             wp.status AS wp_status, wp.stage AS wp_stage,
             wp.next_review_date AS wp_next, wp.last_review_date AS wp_last,
             wp.review_count AS wp_count, wp.correct_count AS wp_correct,
             wp.unclear_count AS wp_unclear, wp.wrong_count AS wp_wrong,
             (CASE WHEN wp.next_review_date = ? THEN 0 ELSE 1 END) AS is_overdue
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date IS NOT NULL
        AND wp.next_review_date <= ?
      ORDER BY is_overdue ASC,
               (CASE WHEN wp.next_review_date = ? THEN 0
                     ELSE -julianday(wp.next_review_date) END) DESC,
               wp.next_review_date ASC,
               wp.word_id ASC
    ''', [today, today, today]);

    return rows.map((r) {
      return {
        'word': Word.fromMap(r),
        'progress': WordProgress.fromMap({
          'word_id': r['id'],
          'status': r['wp_status'],
          'first_learned_date': null,
          'stage': r['wp_stage'],
          'next_review_date': r['wp_next'],
          'last_review_date': r['wp_last'],
          'review_count': r['wp_count'],
          'correct_count': r['wp_correct'],
          'unclear_count': r['wp_unclear'],
          'wrong_count': r['wp_wrong'],
          'mastered_date': null,
        }),
        'is_overdue': r['is_overdue'] == 1,
      };
    }).toList();
  }

  /// 指定状态查询（日历详情用）
  Future<List<WordProgress>> progressByStatusList(List<int> statuses) async {
    final db = await _db.database;
    final marks = List.filled(statuses.length, '?').join(',');
    final rows = await db.rawQuery('''
      SELECT wp.* FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0 AND wp.status IN ($marks)
      ORDER BY wp.word_id ASC
    ''', statuses);
    return rows.map(WordProgress.fromMap).toList();
  }

  /// 正式复习答题事务。
  Future<ReviewOutcome> answer({
    required int wordId,
    required ReviewResult eval,
    required String today,
    required String createdAt,
  }) async {
    final db = await _db.database;
    ReviewOutcome? outcome;
    await db.transaction((txn) async {
      final wordRows = await txn.query('words', where: 'id = ?', whereArgs: [wordId], limit: 1);
      if (wordRows.isEmpty) throw StateError('word not found');
      final word = Word.fromMap(wordRows.first);

      final proRows = await txn.query('word_progress',
          where: 'word_id = ?', whereArgs: [wordId], limit: 1);
      if (proRows.isEmpty) throw StateError('word has no progress, cannot review');
      final before = WordProgress.fromMap(proRows.first);

      // 未到期词不允许复习（防御）
      if (before.status != 1 && before.status != 2) {
        throw StateError('word status ${before.status} not reviewable');
      }
      if (before.nextReviewDate == null || before.nextReviewDate!.compareTo(today) > 0) {
        throw StateError('word not due');
      }

      final after = applyReview(word: before, eval: eval, today: today);
      await txn.update('word_progress', after.toMap(),
          where: 'word_id = ?', whereArgs: [wordId]);

      await txn.insert('activity_logs', {
        'word_id': wordId,
        'date': today,
        'type': 'review',
        'stage_before': before.stage,
        'stage_after': after.stage,
        'result': eval == ReviewResult.pass
            ? QuizResultCode.correct
            : (eval == ReviewResult.unclear ? QuizResultCode.unclear : QuizResultCode.wrong),
        'created_at': createdAt,
      });

      // 今日复习去重：INSERT OR IGNORE；统计仅当实际插入 +1
      final rc = await txn.insert('daily_reviewed_words', {
        'date': today,
        'word_id': wordId,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);

      final rows = await txn.query('daily_stats',
          columns: ['reviewed_words'], where: 'date = ?', whereArgs: [today], limit: 1);
      if (rc > 0) {
        if (rows.isEmpty) {
          await txn.insert('daily_stats', {
            'date': today,
            'new_words': 0,
            'reviewed_words': 1,
            'learned_groups': 0,
            'all_done': 0,
          });
        } else {
          final rv = (rows.first['reviewed_words'] as int? ?? 0) + 1;
          await txn.update('daily_stats', {'reviewed_words': rv},
              where: 'date = ?', whereArgs: [today]);
        }
      }

      outcome = ReviewOutcome(
        word: word,
        progress: after,
        eval: eval,
        today: today,
        countedReviewed: rc > 0,
      );
    });
    return outcome!;
  }

  /// 放弃卡片（不改进度）
  Future<void> skip({required int wordId}) async {
    // 无任何写操作；提供占位以便未来扩展
  }
}