import '../data/db_helper.dart';

/// 词库归档/取消归档/彻底删除。
class ArchiveService {
  final DbHelper _dbHelper;

  ArchiveService({DbHelper? db}) : _dbHelper = db ?? DbHelper.instance;

  Future<int> archive(int bookId) async {
    final db = await _dbHelper.database;
    return db.update('books', {'archived': 1}, where: 'id = ?', whereArgs: [bookId]);
  }

  Future<int> unarchive(int bookId) async {
    final db = await _dbHelper.database;
    return db.update('books', {'archived': 0}, where: 'id = ?', whereArgs: [bookId]);
  }

  /// 彻底删除：调用方必须先完成归档 + 二次确认 + 自动备份成功。
  Future<void> deleteBook(int bookId) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final rows = await txn.query('books', columns: ['archived'],
          where: 'id = ?', whereArgs: [bookId], limit: 1);
      if (rows.isEmpty) throw StateError('book not found');
      if ((rows.first['archived'] as int? ?? 0) != 1) {
        throw StateError('book must be archived before permanent delete');
      }
      await txn.delete('books', where: 'id = ?', whereArgs: [bookId]);
    });
    // 删除后校验外键
    final fcd = await _dbHelper.database;
    final fc = await fcd.rawQuery('PRAGMA foreign_key_check');
    if (fc.isNotEmpty) {
      throw StateError('foreign_key_check violations after delete: ${fc.length}');
    }
  }

  Future<bool> isArchived(int bookId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('books', columns: ['archived'],
        where: 'id = ?', whereArgs: [bookId], limit: 1);
    if (rows.isEmpty) return false;
    return (rows.first['archived'] as int? ?? 0) == 1;
  }
}