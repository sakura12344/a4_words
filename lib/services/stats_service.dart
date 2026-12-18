import '../data/db_helper.dart';
import '../data/repositories/daily_repository.dart';
import '../data/repositories/progress_repository.dart';
import '../models/daily_stat.dart';
import '../models/word_progress.dart';
import '../utils/date_utils.dart';

/// 月视图统计条目
class DayInfo {
  final String date;
  final int newWords;
  final int reviewedWords;
  final int learnedGroups;
  final bool allDone;
  final bool isStudyDay; // 当天存在 learn/review 业务记录

  const DayInfo({
    required this.date,
    required this.newWords,
    required this.reviewedWords,
    required this.learnedGroups,
    required this.allDone,
    required this.isStudyDay,
  });
}

/// 统计与日历服务
class StatsService {
  final DbHelper _db;
  final DailyRepository _daily;
  final ProgressRepository _progress;

  StatsService({DbHelper? db, DailyRepository? daily, ProgressRepository? progress})
      : _db = db ?? DbHelper.instance,
        _daily = daily ?? DailyRepository(),
        _progress = progress ?? ProgressRepository();

  /// 月统计（含学习活动日标记）
  Future<List<DayInfo>> monthStats(int year, int month) async {
    final db = await _db.database;
    final first = DateTime(year, month, 1);
    final last = DateTime(year, month + 1, 0);
    final from = DateUtils.format(first);
    final to = DateUtils.format(last);

    final stats = await _daily.statsBetween(from, to);
    final statMap = {for (final s in stats) s.date: s};

    final activityRows = await db.rawQuery('''
      SELECT date, COUNT(*) c FROM activity_logs
      WHERE date >= ? AND date <= ? AND type IN ('learn','review')
      GROUP BY date
    ''', [from, to]);
    final activityMap = {for (final r in activityRows) r['date'] as String: (r['c'] as int) > 0};

    final result = <DayInfo>[];
    for (var i = 0; i < _daysInMonth(first); i++) {
      final d = DateTime(first.year, first.month, 1 + i);
      final s = DateUtils.format(d);
      final stat = statMap[s];
      result.add(DayInfo(
        date: s,
        newWords: stat?.newWords ?? 0,
        reviewedWords: stat?.reviewedWords ?? 0,
        learnedGroups: stat?.learnedGroups ?? 0,
        allDone: stat?.allDone == 1,
        isStudyDay: activityMap[s] ?? false,
      ));
    }
    return result;
  }

  /// 连续打卡天数（从最近的活动日向前回溯；可指定基准日）
  Future<int> consecutiveStudyDays({DateTime? base}) async {
    final baseDate = base ?? DateTime.now();
    final db = await _db.database;

    // 活动日（learn/review）
    final rows = await db.rawQuery('''
      SELECT DISTINCT date FROM activity_logs
      WHERE type IN ('learn','review') AND date <= ?
      ORDER BY date DESC
    ''', [DateUtils.format(baseDate)]);
    final dates = rows.map((r) => r['date'] as String).toSet();

    var cursor = baseDate;
    // 基准日若未被覆盖，从基准日回退到最近活动日；若基准日有活动则从基准日开始
    if (!dates.contains(DateUtils.format(cursor))) {
      // 向前找最近活动日
      var found = false;
      for (var i = 1; i <= 3650; i++) {
        final ds = DateUtils.addDays(DateUtils.format(cursor), -i);
        if (dates.contains(ds)) {
          cursor = DateUtils.parse(ds);
          found = true;
          break;
        }
        if (DateUtils.parse(ds).year < 1970) break;
      }
      if (!found) return 0;
    }

    var count = 0;
    for (var i = 0; i < 3650; i++) {
      if (dates.contains(DateUtils.format(cursor))) {
        count++;
      } else {
        break;
      }
      cursor = DateUtils.parse(DateUtils.addDays(DateUtils.format(cursor), -1));
    }
    return count;
  }

  /// 今日数字（归档过滤）
  Future<({int due, int learnedToday, int mastered})> todayNumbers() async {
    final today = DateUtils.today();
    final dueRows = await _progress.dueToday(today);
    final overdueRows = await _progress.overdueList(today);
    final dueCount = dueRows.length + overdueRows.length;

    final statsToday = await _daily.stat(today);
    final learnedToday = statsToday?.newWords ?? 0;
    final mastered = await _progress.masteredCount();
    return (due: dueCount, learnedToday: learnedToday, mastered: mastered);
  }

  int _daysInMonth(DateTime d) => DateTime(d.year, d.month + 1, 0).day;

  /// 一个单词的进度（测试辅助）
  Future<WordProgress?> progressOf(int wordId) => _progress.find(wordId);

  /// 批量进度
  Future<List<WordProgress>> progressOfMany(List<int> ids) => _progress.findMany(ids);

  /// 最近 N 天概览
  Future<List<DailyStat>> lastDays(int n) async {
    final today = DateTime.now();
    final todayStr = DateUtils.format(today);
    final from = DateUtils.addDays(todayStr, -(n - 1));
    return _daily.statsBetween(from, todayStr);
  }

  /// 某日背过的单词明细：first_learned_date = date 的未归档词，
  /// 附音标与释义摘要（word_defs 聚合）。
  Future<List<Map<String, dynamic>>> wordsLearnedOn(String date) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT w.id AS word_id, w.word, w.phonetic,
        (SELECT group_concat(
                 CASE WHEN d.pos IS NULL OR d.pos = '' THEN d.meaning
                      ELSE d.pos || ' ' || d.meaning END, '；')
         FROM word_defs d
         WHERE d.word_id = w.id
         ORDER BY d.seq) AS defs_text
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE wp.first_learned_date = ?
        AND b.archived = 0
      ORDER BY w.import_order ASC, w.id ASC
    ''', [date]);
    return rows;
  }
  Future<List<Map<String, dynamic>>> wordsReviewedOn(String date) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT w.id AS word_id, w.word, w.phonetic,
        (SELECT group_concat(
                 CASE WHEN d.pos IS NULL OR d.pos = '' THEN d.meaning
                      ELSE d.pos || ' ' || d.meaning END, '；')
         FROM word_defs d
         WHERE d.word_id = w.id
         ORDER BY d.seq) AS defs_text
      FROM daily_reviewed_words rw
      JOIN words w ON w.id = rw.word_id
      JOIN books b ON b.id = w.book_id
      WHERE rw.date = ?
        AND b.archived = 0
      ORDER BY w.import_order ASC, w.id ASC
    ''', [date]);
    return rows;
  }}