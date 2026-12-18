import '../../models/word.dart';
import '../../models/word_def.dart';
import '../db_helper.dart';

class WordRepository {
  final DbHelper _dbHelper;

  WordRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<List<Word>> findByBook(int bookId, {bool includeArchived = true}) async {
    final db = await _dbHelper.database;
    if (includeArchived) {
      final rows = await db.query('words',
          where: 'book_id = ?', whereArgs: [bookId], orderBy: 'import_order ASC');
      return rows.map(Word.fromMap).toList();
    }
    final rows = await db.rawQuery('''
      SELECT w.* FROM words w
      JOIN books b ON b.id = w.book_id
      WHERE w.book_id = ? AND b.archived = 0
      ORDER BY w.import_order ASC
    ''', [bookId]);
    return rows.map(Word.fromMap).toList();
  }

  Future<Word?> findById(int id) async {
    final db = await _dbHelper.database;
    final rows = await db.query('words', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Word.fromMap(rows.first);
  }

  Future<Word?> findByNorm(int bookId, String wordNorm) async {
    final db = await _dbHelper.database;
    final rows = await db.query('words',
        where: 'book_id = ? AND word_norm = ?', whereArgs: [bookId, wordNorm], limit: 1);
    if (rows.isEmpty) return null;
    return Word.fromMap(rows.first);
  }

  Future<int> insert(Word word) async {
    final db = await _dbHelper.database;
    return db.insert('words', word.toMap()..remove('id'));
  }

  Future<int> nextImportOrder(int bookId) async {
    final db = await _dbHelper.database;
    final rows = await db.rawQuery(
        'SELECT COALESCE(MAX(import_order), -1) + 1 AS n FROM words WHERE book_id = ?', [bookId]);
    return rows.first['n'] as int;
  }

  Future<List<WordDef>> defsForWord(int wordId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('word_defs',
        where: 'word_id = ?', whereArgs: [wordId], orderBy: 'seq ASC');
    return rows.map(WordDef.fromMap).toList();
  }

  Future<List<WordDef>> defsForWords(List<int> wordIds) async {
    if (wordIds.isEmpty) return [];
    final db = await _dbHelper.database;
    final marks = List.filled(wordIds.length, '?').join(',');
    final rows = await db.query('word_defs',
        where: 'word_id IN ($marks)', whereArgs: wordIds, orderBy: 'seq ASC');
    return rows.map(WordDef.fromMap).toList();
  }

  Future<int> insertDef(WordDef def) async {
    final db = await _dbHelper.database;
    return db.insert('word_defs', def.toMap()..remove('id'));
  }
}