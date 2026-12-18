import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../utils/date_utils.dart';

/// 数据库单例：连接配置、建表、迁移、事务入口。
/// schema 版本 = 4。
class DbHelper {
  DbHelper._();
  static final DbHelper instance = DbHelper._();

  static const int schemaVersion = 4;
  static const String dbFileName = 'a4_words.db';

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final path = p.join(await _databasePath(), dbFileName);
    _db = await openDatabase(
      path,
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        final row = await db.rawQuery('PRAGMA foreign_keys');
        final enabled = row.isNotEmpty ? (row.first.values.first as int? ?? 0) == 1 : false;
        if (!enabled) {
          throw StateError('PRAGMA foreign_keys must be enabled');
        }
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  /// 以指定路径打开数据库（staging 校验用，只读）。
  Future<Database> openReadOnly(String path) {
    return openDatabase(path, readOnly: true);
  }

  /// 在指定文件路径上创建全新数据库（恢复替换流程内迁移用）。
  Future<Database> openAt(String path, {int? targetVersion}) async {
    return openDatabase(
      path,
      version: targetVersion ?? schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<String> _databasePath() async {
    try {
      return await getDatabasesPath();
    } catch (_) {
      return '.';
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('BEGIN');
    try {
      await _createAll(db);
      await db.execute('COMMIT');
    } catch (_) {
      await db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> _createAll(Database db) async {
    await db.execute('''
CREATE TABLE books (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  name          TEXT NOT NULL UNIQUE,
  description   TEXT,
  src_format    TEXT,
  raw_json      TEXT,
  imported_at   TEXT NOT NULL,
  archived      INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0,1))
)''');

    await db.execute('''
CREATE TABLE words (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id       INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
  word          TEXT NOT NULL,
  word_norm     TEXT NOT NULL DEFAULT '',
  phonetic      TEXT,
  example       TEXT,
  defs_raw      TEXT NOT NULL,
  src_group     INTEGER,
  src_time      TEXT,
  src_seq       INTEGER,
  import_order  INTEGER NOT NULL,
  raw_json      TEXT,
  UNIQUE (book_id, word),
  UNIQUE (book_id, word_norm)
)''');

    await db.execute('''
CREATE TABLE word_defs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  word_id       INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  pos           TEXT,
  meaning       TEXT NOT NULL,
  seq           INTEGER NOT NULL,
  UNIQUE (word_id, seq)
)''');

    await db.execute('CREATE INDEX idx_words_book_order ON words(book_id, import_order)');
    await db.execute('CREATE INDEX idx_words_book_group_seq ON words(book_id, src_group, src_seq)');

    await db.execute('''
CREATE TRIGGER trg_words_word_norm_insert
BEFORE INSERT ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END''');

    await db.execute('''
CREATE TRIGGER trg_words_word_norm_update
BEFORE UPDATE OF word_norm ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END''');

    await db.execute('''
CREATE TABLE word_progress (
  word_id              INTEGER PRIMARY KEY REFERENCES words(id) ON DELETE CASCADE,
  status               INTEGER NOT NULL DEFAULT 0 CHECK (status BETWEEN 0 AND 3),
  first_learned_date   TEXT,
  stage                INTEGER NOT NULL DEFAULT 0 CHECK (stage BETWEEN 0 AND 6),
  next_review_date     TEXT,
  last_review_date     TEXT,
  review_count         INTEGER NOT NULL DEFAULT 0,
  correct_count        INTEGER NOT NULL DEFAULT 0,
  unclear_count        INTEGER NOT NULL DEFAULT 0,
  wrong_count          INTEGER NOT NULL DEFAULT 0,
  mastered_date        TEXT
)''');
    await db.execute('CREATE INDEX idx_progress_due ON word_progress(status, next_review_date)');

    await db.execute('''
CREATE TABLE study_sessions (
  id                INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id           INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
  study_date        TEXT NOT NULL,
  plan_groups       INTEGER NOT NULL CHECK (plan_groups > 0),
  cur_group_index   INTEGER NOT NULL DEFAULT 0,
  phase             TEXT NOT NULL DEFAULT 'learning'
                    CHECK (phase IN ('learning','daily_review','done')),
  status            INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0,1)),
  created_at        TEXT NOT NULL
)''');
    await db.execute('CREATE INDEX idx_study_sessions_date ON study_sessions(study_date, status)');

    await db.execute('''
CREATE TABLE study_groups (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id  INTEGER NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
  seq         INTEGER NOT NULL,
  status      INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0,1)),
  step        TEXT NOT NULL DEFAULT 'cards',
  UNIQUE (session_id, seq)
)''');

    await db.execute('''
CREATE TABLE group_words (
  group_id        INTEGER NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
  word_id         INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  position        INTEGER NOT NULL CHECK (position BETWEEN 1 AND 3),
  quiz_pending    INTEGER NOT NULL DEFAULT 0 CHECK (quiz_pending IN (0,1)),
  quiz_retry_done INTEGER NOT NULL DEFAULT 0 CHECK (quiz_retry_done IN (0,1)),
  PRIMARY KEY (group_id, word_id),
  UNIQUE (group_id, position)
)''');
    await db.execute('CREATE INDEX idx_group_words_word ON group_words(word_id)');

    await db.execute('''
CREATE TABLE group_quiz_attempts (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id        INTEGER NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
  word_id         INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  question_order  INTEGER NOT NULL,
  attempt_no      INTEGER NOT NULL,
  phase           TEXT NOT NULL CHECK (phase IN ('first','retry')),
  selected_option TEXT,
  correct_option  TEXT,
  is_correct      INTEGER NOT NULL CHECK (is_correct IN (0,1)),
  created_at      TEXT NOT NULL,
  UNIQUE (group_id, word_id, phase, attempt_no),
  FOREIGN KEY (group_id, word_id)
    REFERENCES group_words(group_id, word_id) ON DELETE CASCADE
)''');

    await db.execute('''
CREATE TABLE daily_learning_days (
  study_date       TEXT PRIMARY KEY,
  plan_revision    INTEGER NOT NULL DEFAULT 0,
  planned_groups   INTEGER NOT NULL DEFAULT 0,
  all_groups_done  INTEGER NOT NULL DEFAULT 0 CHECK (all_groups_done IN (0,1)),
  review_done      INTEGER NOT NULL DEFAULT 0 CHECK (review_done IN (0,1)),
  all_done         INTEGER NOT NULL DEFAULT 0 CHECK (all_done IN (0,1)),
  updated_at       TEXT NOT NULL
)''');

    await db.execute('''
CREATE TABLE daily_review_items (
  study_date       TEXT NOT NULL,
  word_id          INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  state            TEXT NOT NULL DEFAULT 'pending'
                   CHECK (state IN ('pending','retry_pending','done')),
  first_result     INTEGER,
  retry_done       INTEGER NOT NULL DEFAULT 0 CHECK (retry_done IN (0,1)),
  PRIMARY KEY (study_date, word_id)
)''');

    await db.execute('''
CREATE TABLE activity_logs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  word_id       INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  date          TEXT NOT NULL,
  type          TEXT NOT NULL
                CHECK (type IN ('learn','group_quiz','daily_review','review')),
  stage_before  INTEGER,
  stage_after   INTEGER,
  result        INTEGER,
  created_at    TEXT NOT NULL
)''');
    await db.execute('CREATE INDEX idx_activity_date_type ON activity_logs(date, type)');

    await db.execute('''
CREATE TABLE daily_reviewed_words (
  date       TEXT NOT NULL,
  word_id    INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  PRIMARY KEY(date, word_id)
)''');

    await db.execute('''
CREATE TABLE daily_stats (
  date            TEXT PRIMARY KEY,
  new_words       INTEGER NOT NULL DEFAULT 0,
  reviewed_words  INTEGER NOT NULL DEFAULT 0,
  learned_groups  INTEGER NOT NULL DEFAULT 0,
  all_done        INTEGER NOT NULL DEFAULT 0 CHECK (all_done IN (0,1))
)''');

    await db.execute('''
CREATE TABLE app_settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
)''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    await db.execute('BEGIN');
    try {
      if (oldVersion < 2) {
        await db.execute(
            "ALTER TABLE books ADD COLUMN archived INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0,1))");
      }
      if (oldVersion < 3) {
        await _migrateToV3(db);
      }
      if (oldVersion < 4) {
        await _migrateToV4(db);
      }
      await db.execute('COMMIT');
    } catch (_) {
      await db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// v3 -> v4：历史「已学」词按学习日期到今天的间隔补算复习进度。
  /// 避免补录到过去日期的词全部堵在今天复习。
  Future<void> _migrateToV4(Database db) async {
    final today = DateUtils.today();
    await db.rawUpdate('''
      UPDATE word_progress
      SET stage = CASE
            WHEN julianday(?) - julianday(first_learned_date) >= 30 THEN 6
            WHEN julianday(?) - julianday(first_learned_date) >= 15 THEN 5
            WHEN julianday(?) - julianday(first_learned_date) >= 7 THEN 4
            WHEN julianday(?) - julianday(first_learned_date) >= 4 THEN 3
            WHEN julianday(?) - julianday(first_learned_date) >= 2 THEN 2
            WHEN julianday(?) - julianday(first_learned_date) >= 1 THEN 1
            ELSE 0
          END,
          next_review_date = CASE
            WHEN julianday(?) - julianday(first_learned_date) >= 30 THEN NULL
            WHEN julianday(?) - julianday(first_learned_date) >= 15 THEN date(first_learned_date, '+30 day')
            WHEN julianday(?) - julianday(first_learned_date) >= 7 THEN date(first_learned_date, '+15 day')
            WHEN julianday(?) - julianday(first_learned_date) >= 4 THEN date(first_learned_date, '+7 day')
            WHEN julianday(?) - julianday(first_learned_date) >= 2 THEN date(first_learned_date, '+4 day')
            WHEN julianday(?) - julianday(first_learned_date) >= 1 THEN date(first_learned_date, '+2 day')
            ELSE date(first_learned_date, '+1 day')
          END,
          status = CASE
            WHEN julianday(?) - julianday(first_learned_date) >= 30 THEN 3
            WHEN julianday(?) - julianday(first_learned_date) >= 1 THEN 2
            ELSE status
          END
      WHERE status IN (1, 2)
        AND stage = 0
        AND first_learned_date IS NOT NULL
        AND date(first_learned_date) = first_learned_date
    ''', List.filled(12, today));
  }
  /// v2 -> v3：word_norm 列 + 触发器 + 唯一索引 + 各业务新表。
  Future<void> _migrateToV3(Database db) async {
    await db.execute("ALTER TABLE words ADD COLUMN word_norm TEXT NOT NULL DEFAULT ''");

    final rows = await db.rawQuery("SELECT id, word FROM words WHERE word_norm = ''");
    for (final row in rows) {
      final id = row['id'] as int;
      final word = row['word'] as String;
      final norm = word.trim().toLowerCase();
      await db.rawUpdate('UPDATE words SET word_norm = ? WHERE id = ?', [norm, id]);
    }

    final dup = await db.rawQuery('''
      SELECT book_id, word_norm, COUNT(*) c FROM words
      GROUP BY book_id, word_norm HAVING c > 1 LIMIT 1
    ''');
    if (dup.isNotEmpty) {
      throw StateError('word_norm conflict detected, migration aborted');
    }

    await db.execute('''
CREATE UNIQUE INDEX IF NOT EXISTS uq_words_book_norm ON words(book_id, word_norm)
''');

    await db.execute('''
CREATE TRIGGER IF NOT EXISTS trg_words_word_norm_insert
BEFORE INSERT ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END''');

    await db.execute('''
CREATE TRIGGER IF NOT EXISTS trg_words_word_norm_update
BEFORE UPDATE OF word_norm ON words
WHEN NEW.word_norm = ''
BEGIN
  SELECT RAISE(ABORT, 'word_norm is required');
END''');

    await db.execute('''
CREATE TABLE study_sessions_new (
  id                INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id           INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
  study_date        TEXT NOT NULL,
  plan_groups       INTEGER NOT NULL CHECK (plan_groups > 0),
  cur_group_index   INTEGER NOT NULL DEFAULT 0,
  phase             TEXT NOT NULL DEFAULT 'learning'
                    CHECK (phase IN ('learning','daily_review','done')),
  status            INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0,1)),
  created_at        TEXT NOT NULL
)''');

    await db.execute('''
INSERT INTO study_sessions_new (id, book_id, study_date, plan_groups, cur_group_index, phase, status, created_at)
SELECT
  s.id,
  COALESCE(
    (SELECT w.book_id FROM study_groups g
       JOIN group_words gw ON gw.group_id = g.id
       JOIN words w ON w.id = gw.word_id
      WHERE g.session_id = s.id LIMIT 1),
    (SELECT MIN(b.id) FROM books b)
  ) AS book_id,
  s.study_date, s.plan_groups, s.cur_group_index, s.phase, s.status, s.created_at
FROM study_sessions s
''');
    final orphan = await db.rawQuery('''
      SELECT COUNT(*) c FROM study_sessions_new WHERE book_id IS NULL
    ''');
    if ((orphan.first['c'] as int) > 0) {
      throw StateError('orphan sessions without book, migration aborted');
    }
    await db.execute('DROP TABLE study_sessions');
    await db.execute('ALTER TABLE study_sessions_new RENAME TO study_sessions');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_study_sessions_date ON study_sessions(study_date, status)');

    await db.execute('''
CREATE TABLE group_quiz_attempts (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  group_id        INTEGER NOT NULL REFERENCES study_groups(id) ON DELETE CASCADE,
  word_id         INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  question_order  INTEGER NOT NULL,
  attempt_no      INTEGER NOT NULL,
  phase           TEXT NOT NULL CHECK (phase IN ('first','retry')),
  selected_option TEXT,
  correct_option  TEXT,
  is_correct      INTEGER NOT NULL CHECK (is_correct IN (0,1)),
  created_at      TEXT NOT NULL,
  UNIQUE (group_id, word_id, phase, attempt_no)
)''');

    await db.execute('''
CREATE TABLE daily_learning_days (
  study_date       TEXT PRIMARY KEY,
  plan_revision    INTEGER NOT NULL DEFAULT 0,
  planned_groups   INTEGER NOT NULL DEFAULT 0,
  all_groups_done  INTEGER NOT NULL DEFAULT 0 CHECK (all_groups_done IN (0,1)),
  review_done      INTEGER NOT NULL DEFAULT 0 CHECK (review_done IN (0,1)),
  all_done         INTEGER NOT NULL DEFAULT 0 CHECK (all_done IN (0,1)),
  updated_at       TEXT NOT NULL
)''');

    await db.execute('''
CREATE TABLE daily_review_items (
  study_date       TEXT NOT NULL,
  word_id          INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  state            TEXT NOT NULL DEFAULT 'pending'
                   CHECK (state IN ('pending','retry_pending','done')),
  first_result     INTEGER,
  retry_done       INTEGER NOT NULL DEFAULT 0 CHECK (retry_done IN (0,1)),
  PRIMARY KEY (study_date, word_id)
)''');

    await db.execute('''
CREATE TABLE daily_reviewed_words (
  date       TEXT NOT NULL,
  word_id    INTEGER NOT NULL REFERENCES words(id) ON DELETE CASCADE,
  PRIMARY KEY(date, word_id)
)''');
  }

  /// 事务包装
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) async {
    final db = await database;
    return db.transaction(action);
  }

  Future<Database> get dbInstance async => database;

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  void reset() {
    _db = null;
  }
}

/// 备份恢复校验用：必需表清单。
class SchemaValidator {
  static const requiredTables = <String>[
    'books',
    'words',
    'word_defs',
    'word_progress',
    'study_sessions',
    'study_groups',
    'group_words',
    'group_quiz_attempts',
    'daily_learning_days',
    'daily_review_items',
    'activity_logs',
    'daily_reviewed_words',
    'daily_stats',
    'app_settings',
  ];
}