import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'data/db_helper.dart';
import 'data/repositories/daily_repository.dart';
import 'data/repositories/progress_repository.dart';
import 'data/repositories/settings_repository.dart';
import 'services/archive_service.dart';
import 'services/backup_service.dart';
import 'services/daily_review_service.dart';
import 'services/import_service.dart';
import 'services/json_backup_service.dart';
import 'services/notification_service.dart';
import 'services/review_service.dart';
import 'services/stats_service.dart';
import 'services/study_service.dart';
import 'state/calendar_state.dart';
import 'state/home_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化数据库（含迁移与外键校验）
  await DbHelper.instance.database;

  runApp(const A4WordsApp());
}

class A4WordsApp extends StatelessWidget {
  const A4WordsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final db = DbHelper.instance;
    final settingsRepo = SettingsRepository(db);
    final dailyRepo = DailyRepository(db);
    final progressRepo = ProgressRepository(db);

    final statsService = StatsService(db: db, daily: dailyRepo, progress: progressRepo);
    final studyService = StudyService(db);
    final dailyReviewService = DailyReviewService(db);
    final reviewService = ReviewService(db, progressRepo);
    final notificationService = NotificationService(db: db);
    final importService = ImportService(db: db);
    final backupService = BackupService(db: db);
    final jsonBackup = JsonBackupService(db: db);
    final archiveService = ArchiveService(db: db);

    // 非阻塞调度通知
    notificationService.scheduleDaily();

    return MultiProvider(
      providers: [
        Provider<DbHelper>.value(value: db),
        Provider<StudyService>.value(value: studyService),
        Provider<ImportService>.value(value: importService),
        Provider<ReviewService>.value(value: reviewService),
        Provider<DailyReviewService>.value(value: dailyReviewService),
        Provider<StatsService>.value(value: statsService),
        Provider<NotificationService>.value(value: notificationService),
        Provider<ArchiveService>.value(value: archiveService),
        Provider<BackupService>.value(value: backupService),
        Provider<SettingsRepository>.value(value: settingsRepo),
        Provider<JsonBackupService>.value(value: jsonBackup),
        ChangeNotifierProvider(
            create: (_) => HomeState(stats: statsService, db: db)),
        ChangeNotifierProvider(
            create: (_) =>
                CalendarState(stats: statsService, dailyReview: dailyReviewService)),
      ],
      child: MaterialApp.router(
        title: '记单词',
        theme: AppTheme.light(),
        routerConfig: buildRouter(),
      ),
    );
  }
}