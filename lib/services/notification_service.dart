import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../data/db_helper.dart';
import '../utils/date_utils.dart';

/// 通知调度服务：统一管理本应用的通知 ID/类别，先取消再注册。
class NotificationService {
  final DbHelper _dbHelper;
  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  NotificationService({DbHelper? db, FlutterLocalNotificationsPlugin? plugin})
      : _dbHelper = db ?? DbHelper.instance,
        _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  // 本应用管理的通知 ID
  static const _learningId = 1001;
  static const _reviewId = 1002;

  Future<void> init() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);
    await _plugin.initialize(settings);
    _initialized = true;
  }

  /// 调度提醒。学习默认 20:00，复习默认 20:30。
  /// 学习：今日无学习活动时触发；复习：存在到期/逾期（排除归档）时触发。
  Future<void> scheduleDaily() async {
    await init();
    await _cancelManaged();
    final today = DateUtils.today();

    // 学习提醒
    final hasStudy = await _hasStudyActivity(today);
    if (!hasStudy) {
      final t = DateTime.now();
      final target = DateTime(t.year, t.month, t.day, 20, 0);
      final when = target.isBefore(DateTime.now())
          ? target.add(const Duration(days: 1))
          : target;
      await _plugin.zonedSchedule(
        _learningId,
        '今日学习提醒',
        '今天还没有学习，去记几个单词吧',
        tz.TZDateTime.from(when, tz.local),
        const NotificationDetails(
          android: AndroidNotificationDetails('learning', '学习提醒',
              channelDescription: '每日学习提醒'),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }

    // 复习提醒（携带逾期数量）
    final dueCount = await _dueCountExcludingArchived(today);
    if (dueCount > 0) {
      final t = DateTime.now();
      final target = DateTime(t.year, t.month, t.day, 20, 30);
      final when = target.isBefore(DateTime.now())
          ? target.add(const Duration(days: 1))
          : target;
      await _plugin.zonedSchedule(
        _reviewId,
        '复习提醒',
        '你有 $dueCount 个单词到期，记得复习',
        tz.TZDateTime.from(when, tz.local),
        const NotificationDetails(
          android: AndroidNotificationDetails('review', '复习提醒',
              channelDescription: '每日复习提醒'),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
    }
  }

  /// 计算到期/逾期数量（排除归档，§11）
  Future<int> _dueCountExcludingArchived(String today) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT COUNT(*) c FROM word_progress wp
      JOIN words w ON w.id = wp.word_id
      JOIN books b ON b.id = w.book_id
      WHERE b.archived = 0
        AND wp.status IN (1,2)
        AND wp.next_review_date IS NOT NULL
        AND wp.next_review_date <= ?
    ''', [today]);
    return rows.first['c'] as int;
  }

  Future<bool> _hasStudyActivity(String today) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT COUNT(*) c FROM activity_logs
      WHERE date = ? AND type IN ('learn','review')
    ''', [today]);
    return (rows.first['c'] as int) > 0;
  }

  Future<void> _cancelManaged() async {
    await _plugin.cancel(_learningId);
    await _plugin.cancel(_reviewId);
  }

  Future<void> requestPermission() async {
    await init();
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }
}