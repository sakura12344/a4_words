import 'package:sqflite/sqflite.dart';
import '../db_helper.dart';

class SettingsRepository {
  final DbHelper _dbHelper;

  SettingsRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<String?> get(String key) async {
    final db = await _dbHelper.database;
    final rows = await db.query('app_settings', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  Future<int> put(String key, String value) async {
    final db = await _dbHelper.database;
    return db.insert('app_settings', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, String>> all() async {
    final db = await _dbHelper.database;
    final rows = await db.query('app_settings');
    return {for (final r in rows) r['key'] as String: r['value'] as String};
  }
}