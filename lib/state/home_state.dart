import 'safe_notifier.dart';
import '../data/db_helper.dart';
import '../models/book.dart';
import '../services/stats_service.dart';
import '../utils/date_utils.dart';

/// 首页状态：今日新学、待复习、逾期数量、连续打卡。
class HomeState extends SafeNotifier {
  final StatsService _stats;
  final DbHelper _db;

  bool loading = true;
  int todayNew = 0;
  int dueCount = 0;
  int overdueCount = 0;
  int masteredCount = 0;
  int streak = 0;
  bool allDoneToday = false;
  String? error;

  HomeState({required StatsService stats, DbHelper? db})
      : _stats = stats,
        _db = db ?? DbHelper.instance;

  Future<void> refresh() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final today = DateUtils.today();
      final rows = await _stats.lastDays(1);
      final todayStat = rows.isEmpty ? null : rows.first;
      todayNew = todayStat?.newWords ?? 0;
      allDoneToday = todayStat?.allDone == 1;

      final nums = await _stats.todayNumbers();
      dueCount = nums.due;
      masteredCount = nums.mastered;

      // due/overdue 分开
      final detail = await _dueDetail(today);
      dueCount = detail.$1;
      overdueCount = detail.$2;

      streak = await _stats.consecutiveStudyDays();
    } catch (e) {
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<(int, int)> _dueDetail(String today) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT
        SUM(CASE WHEN wp.next_review_date = ? THEN 1 ELSE 0 END) AS today_due,
        SUM(CASE WHEN wp.next_review_date < ? THEN 1 ELSE 0 END) AS overdue
      FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date IS NOT NULL
        AND wp.next_review_date <= ?
    ''', [today, today, today]);
    return ((rows.first['today_due'] as int? ?? 0), (rows.first['overdue'] as int? ?? 0));
  }
}

/// 词库列表状态（学习/设置页共享）
class BookListState extends SafeNotifier {
  final Future<List<Book>> Function() _loader;
  List<Book> books = [];
  bool loading = true;

  BookListState({required Future<List<Book>> Function() loader}) : _loader = loader;

  Future<void> refresh() async {
    loading = true;
    notifyListeners();
    try {
      books = await _loader();
    } finally {
      loading = false;
      notifyListeners();
    }
  }
}