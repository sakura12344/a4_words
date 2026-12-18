import '../../models/book.dart';
import '../db_helper.dart';

class BookRepository {
  final DbHelper _dbHelper;

  BookRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<List<Book>> findAll({bool includeArchived = true}) async {
    final db = await _dbHelper.database;
    final where = includeArchived ? null : 'archived = 0';
    final rows = await db.query('books', where: where, orderBy: 'id ASC');
    return rows.map(Book.fromMap).toList();
  }

  Future<Book?> findById(int id) async {
    final db = await _dbHelper.database;
    final rows = await db.query('books', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Book.fromMap(rows.first);
  }

  Future<Book?> findByName(String name) async {
    final db = await _dbHelper.database;
    final rows = await db.query('books', where: 'name = ?', whereArgs: [name], limit: 1);
    if (rows.isEmpty) return null;
    return Book.fromMap(rows.first);
  }

  Future<int> insert(Book book) async {
    final db = await _dbHelper.database;
    return db.insert('books', book.toMap()..remove('id'));
  }

  Future<int> update(Book book) async {
    final db = await _dbHelper.database;
    return db.update('books', book.toMap()..remove('id'), where: 'id = ?', whereArgs: [book.id]);
  }

  Future<int> setArchived(int id, bool archived) async {
    final db = await _dbHelper.database;
    return db.update('books', {'archived': archived ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> delete(int id) async {
    final db = await _dbHelper.database;
    return db.delete('books', where: 'id = ?', whereArgs: [id]);
  }
}