import 'package:sqflite/sqflite.dart';
import '../../models/daily_learning_day.dart';
import '../../models/daily_review_item.dart';
import '../../models/daily_stat.dart';
import '../../models/activity_log.dart';
import '../db_helper.dart';

class DailyRepository {
  final DbHelper _dbHelper;

  DailyRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<DailyLearningDay?> learningDay(String studyDate) async {
    final db = await _dbHelper.database;
    final rows = await db.query('daily_learning_days',
        where: 'study_date = ?', whereArgs: [studyDate], limit: 1);
    if (rows.isEmpty) return null;
    return DailyLearningDay.fromMap(rows.first);
  }

  Future<int> upsertLearningDay(DailyLearningDay d) async {
    final db = await _dbHelper.database;
    return db.insert('daily_learning_days', d.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<DailyStat?> stat(String date) async {
    final db = await _dbHelper.database;
    final rows = await db.query('daily_stats', where: 'date = ?', whereArgs: [date], limit: 1);
    if (rows.isEmpty) return null;
    return DailyStat.fromMap(rows.first);
  }

  Future<int> upsertStat(DailyStat s) async {
    final db = await _dbHelper.database;
    return db.insert('daily_stats', s.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<DailyStat>> statsBetween(String from, String to) async {
    final db = await _dbHelper.database;
    final rows = await db.query('daily_stats',
        where: 'date >= ? AND date <= ?', whereArgs: [from, to], orderBy: 'date ASC');
    return rows.map(DailyStat.fromMap).toList();
  }

  Future<List<DailyReviewItem>> reviewItems(String studyDate) async {
    final db = await _dbHelper.database;
    final rows = await db.query('daily_review_items',
        where: 'study_date = ?', whereArgs: [studyDate], orderBy: 'word_id ASC');
    return rows.map(DailyReviewItem.fromMap).toList();
  }

  Future<int> upsertReviewItem(DailyReviewItem item) async {
    final db = await _dbHelper.database;
    return db.insert('daily_review_items', item.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> insertActivity(ActivityLog log) async {
    final db = await _dbHelper.database;
    return db.insert('activity_logs', log.toMap()..remove('id'));
  }

  Future<List<ActivityLog>> activitiesOn(String date) async {
    final db = await _dbHelper.database;
    final rows = await db.query('activity_logs',
        where: 'date = ?', whereArgs: [date], orderBy: 'id ASC');
    return rows.map(ActivityLog.fromMap).toList();
  }

  Future<List<ActivityLog>> activitiesBetween(String from, String to) async {
    final db = await _dbHelper.database;
    final rows = await db.query('activity_logs',
        where: 'date >= ? AND date <= ?', whereArgs: [from, to], orderBy: 'id ASC');
    return rows.map(ActivityLog.fromMap).toList();
  }

  Future<int> insertReviewedWord(String date, int wordId) async {
    final db = await _dbHelper.database;
    return db.insert('daily_reviewed_words', {'date': date, 'word_id': wordId},
        conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<int>> reviewedWordIdsOn(String date) async {
    final db = await _dbHelper.database;
    final rows = await db.query('daily_reviewed_words',
        columns: ['word_id'], where: 'date = ?', whereArgs: [date]);
    return rows.map((r) => r['word_id'] as int).toList();
  }
}