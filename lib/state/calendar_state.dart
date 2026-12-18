import 'safe_notifier.dart';
import '../services/stats_service.dart';
import '../services/daily_review_service.dart';
import '../models/daily_review_item.dart';

/// 日历页状态：月统计数据 + 选中日详情。
class CalendarState extends SafeNotifier {
  final StatsService _stats;
  final DailyReviewService _dailyReview;

  int year;
  int month;
  bool loading = true;
  List<DayInfo> days = [];

  String? selectedDate;
  List<DailyReviewItem> selectedReviewItems = [];
  List<Map<String, dynamic>> selectedLearnedWords = [];
  List<Map<String, dynamic>> selectedReviewedWords = [];

  CalendarState({required StatsService stats, required DailyReviewService dailyReview,
    DateTime? initial})
      : _stats = stats,
        _dailyReview = dailyReview,
        year = initial?.year ?? DateTime.now().year,
        month = initial?.month ?? DateTime.now().month;

  Future<void> loadMonth({int? y, int? m}) async {
    year = y ?? year;
    month = m ?? month;
    loading = true;
    notifyListeners();
    try {
      days = await _stats.monthStats(year, month);
      loading = false;
      notifyListeners();
    } catch (e) {
      loading = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> selectDate(String date) async {
    selectedDate = date;
    selectedReviewItems = await _dailyReview.itemsOn(date);
    selectedLearnedWords = await _stats.wordsLearnedOn(date);
    selectedReviewedWords = await _stats.wordsReviewedOn(date);
    notifyListeners();
  }

  void prevMonth() {
    var m = month - 1;
    var y = year;
    if (m < 1) {
      m = 12;
      y--;
    }
    loadMonth(y: y, m: m);
  }

  void nextMonth() {
    var m = month + 1;
    var y = year;
    if (m > 12) {
      m = 1;
      y++;
    }
    loadMonth(y: y, m: m);
  }
}