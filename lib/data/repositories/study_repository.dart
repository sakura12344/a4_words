import '../../models/study_session.dart';
import '../../models/study_group.dart';
import '../../models/group_word.dart';
import '../../models/quiz_attempt.dart';
import '../db_helper.dart';

class StudyRepository {
  final DbHelper _dbHelper;

  StudyRepository([DbHelper? dbHelper]) : _dbHelper = dbHelper ?? DbHelper.instance;

  Future<int> insertSession(StudySession s) async {
    final db = await _dbHelper.database;
    return db.insert('study_sessions', s.toMap()..remove('id'));
  }

  Future<StudySession?> findSession(int id) async {
    final db = await _dbHelper.database;
    final rows = await db.query('study_sessions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return StudySession.fromMap(rows.first);
  }

  Future<List<StudySession>> openSessionOn(String studyDate) async {
    final db = await _dbHelper.database;
    final rows = await db.query('study_sessions',
        where: 'study_date = ? AND status = 0', whereArgs: [studyDate],
        orderBy: 'id ASC');
    return rows.map(StudySession.fromMap).toList();
  }

  Future<List<StudySession>> allOpenSessions() async {
    final db = await _dbHelper.database;
    final rows = await db.query('study_sessions',
        where: 'status = 0', orderBy: 'id ASC');
    return rows.map(StudySession.fromMap).toList();
  }

  Future<int> updateSession(StudySession s) async {
    final db = await _dbHelper.database;
    return db.update('study_sessions', s.toMap()..remove('id'),
        where: 'id = ?', whereArgs: [s.id]);
  }

  Future<int> insertGroup(StudyGroup g) async {
    final db = await _dbHelper.database;
    return db.insert('study_groups', g.toMap()..remove('id'));
  }

  Future<StudyGroup?> findGroup(int id) async {
    final db = await _dbHelper.database;
    final rows = await db.query('study_groups', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return StudyGroup.fromMap(rows.first);
  }

  Future<List<StudyGroup>> groupsOfSession(int sessionId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('study_groups',
        where: 'session_id = ?', whereArgs: [sessionId], orderBy: 'seq ASC');
    return rows.map(StudyGroup.fromMap).toList();
  }

  Future<int> updateGroup(StudyGroup g) async {
    final db = await _dbHelper.database;
    return db.update('study_groups', g.toMap()..remove('id'),
        where: 'id = ?', whereArgs: [g.id]);
  }

  Future<int> insertGroupWord(GroupWord gw) async {
    final db = await _dbHelper.database;
    return db.insert('group_words', gw.toMap());
  }

  Future<List<GroupWord>> groupWords(int groupId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('group_words',
        where: 'group_id = ?', whereArgs: [groupId], orderBy: 'position ASC');
    return rows.map(GroupWord.fromMap).toList();
  }

  Future<int> updateGroupWord(GroupWord gw) async {
    final db = await _dbHelper.database;
    return db.update('group_words', gw.toMap(),
        where: 'group_id = ? AND word_id = ?', whereArgs: [gw.groupId, gw.wordId]);
  }

  Future<int> insertAttempt(QuizAttempt a) async {
    final db = await _dbHelper.database;
    return db.insert('group_quiz_attempts', a.toMap()..remove('id'));
  }

  Future<List<QuizAttempt>> attemptsForGroup(int groupId) async {
    final db = await _dbHelper.database;
    final rows = await db.query('group_quiz_attempts',
        where: 'group_id = ?', whereArgs: [groupId],
        orderBy: 'question_order ASC, attempt_no ASC, id ASC');
    return rows.map(QuizAttempt.fromMap).toList();
  }
}