
import 'package:sqflite/sqflite.dart';
import '../data/db_helper.dart';
import 'schedule_service.dart';
import '../models/group_word.dart';
import '../models/study_group.dart';
import '../models/study_session.dart';
import '../models/word.dart';
import '../utils/date_utils.dart';

/// 组完成事务结果（供页面展示与测试断言）
class GroupCompleteResult {
  final int groupId;
  final int newlyLearnedWords; // 本次实际新插入进度数
  final int newlyLearnedGroups; // 会话本次是否刚完成该组（0/1）

  const GroupCompleteResult({
    required this.groupId,
    required this.newlyLearnedWords,
    required this.newlyLearnedGroups,
  });
}

/// 学习会话服务：创建会话、固定分组快照、组内答题、断点与幂等组完成。
class StudyService {
  final DbHelper _db;

  StudyService([DbHelper? db]) : _db = db ?? DbHelper.instance;

  /// 未学词池：词库未归档、词无进度或 status=0。
  Future<List<Word>> unlearnedWords(int bookId) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT w.*
      FROM words w
      JOIN books b ON b.id = w.book_id
      LEFT JOIN word_progress wp ON wp.word_id = w.id
      WHERE w.book_id = ?
        AND b.archived = 0
        AND (wp.word_id IS NULL OR wp.status = 0)
      ORDER BY
        COALESCE(w.src_group, 2147483647) ASC,
        COALESCE(w.src_seq, 2147483647) ASC,
        w.import_order ASC,
        w.id ASC
    ''', [bookId]);
    return rows.map(Word.fromMap).toList();
  }

  /// 补录已学记录：把未学词池前 [count] 个词标记为已学（status=1、stage=0）。
  /// 首次学习日期为 [studyDate]，次日进入复习计划；已有进度的词跳过不覆盖。
  /// 返回本次实际补录的词数。
  Future<int> backfillLearned({
    required int bookId,
    required int count,
    required String studyDate,
  }) async {
    if (count <= 0) throw ArgumentError.value(count, 'count', 'must be positive');
    final words = await unlearnedWords(bookId);
    if (words.isEmpty) return 0;
    final targets = words.take(count).toList();
    if (targets.isEmpty) return 0;

    final db = await _db.database;

    final todayStr = DateUtils.today();
    final fallback = DateTime.parse(studyDate);
    final countsByDate = <String, int>{};
    var inserted = 0;

    await db.transaction((txn) async {
      for (final w in targets) {
        final learnedDate = _learnedDateFromSrc(fallback, todayStr);
        final p = catchUpProgress(
          wordId: w.id!,
          studyDate: learnedDate,
          today: todayStr,
        );

        final rc = await txn.insert('word_progress', p.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
        if (rc <= 0) continue;
        inserted++;
        countsByDate[learnedDate] = (countsByDate[learnedDate] ?? 0) + 1;

        await txn.insert('activity_logs', {
          'word_id': w.id,
          'date': learnedDate,
          'type': 'learn',
          'result': null,
          'created_at': '${learnedDate}T12:00:00.000',
        }, conflictAlgorithm: ConflictAlgorithm.ignore);

        await _bumpDailyStats(txn, date: learnedDate, newWords: 1);
        await _syncLearningDay(txn, learnedDate);
      }
    });
    return inserted;
  }

  String _learnedDateFromSrc(DateTime fallback, String todayStr) {
    final candidate = DateUtils.format(fallback);
    if (candidate.compareTo(todayStr) > 0) return todayStr;
    return candidate;
  }
  /// 今日学习会话（先找当天未完成会话，没有则按 [numWords] 新建）。
  /// 当天一个会话内追加组，组数不预先固定：学到多少算多少。
  /// [startIndex] 为 1 起的未学词顺序起点。
  Future<StudySession> startDaySession({
    required int bookId,
    required int numWords,
    required String studyDate,
    int startIndex = 1,
  }) async {
    if (numWords <= 0) throw ArgumentError.value(numWords, 'numWords', 'must be positive');
    final db = await _db.database;

    final bookRows = await db.query('books',
        columns: ['archived'], where: 'id = ?', whereArgs: [bookId], limit: 1);
    if (bookRows.isEmpty) throw StateError('book not found');
    if ((bookRows.first['archived'] as int? ?? 0) == 1) {
      throw StateError('archived book cannot create new session');
    }

    final existing = await db.query('study_sessions',
        where: 'book_id = ? AND study_date = ? AND status = 0',
        whereArgs: [bookId, studyDate], orderBy: 'id DESC', limit: 1);
    if (existing.isNotEmpty) {
      return _findSession(StudySession.fromMap(existing.first).id!);
    }

    final allWords = await unlearnedWords(bookId);
    if (allWords.isEmpty) throw StateError('no unlearned words');
    if (startIndex < 1) {
      throw ArgumentError.value(startIndex, 'startIndex', 'must be >= 1');
    }
    final fromIndex = startIndex > allWords.length ? allWords.length : startIndex;
    final words = allWords.sublist(fromIndex - 1);
    final takeWords = words.take(numWords).toList();
    final groups = splitGroups(takeWords);

    late int sessionId;
    final now = DateTime.now().toIso8601String();
    await _db.transaction((txn) async {
      sessionId = await txn.insert('study_sessions', {
        'book_id': bookId,
        'study_date': studyDate,
        'plan_groups': groups.length,
        'cur_group_index': 0,
        'phase': 'learning',
        'status': 0,
        'created_at': now,
      });
      for (var i = 0; i < groups.length; i++) {
        final groupId = await txn.insert('study_groups', {
          'session_id': sessionId,
          'seq': i,
          'status': 0,
          'step': 'cards',
        });
        for (var pos = 0; pos < groups[i].length; pos++) {
          await txn.insert('group_words', {
            'group_id': groupId,
            'word_id': groups[i][pos].id,
            'position': pos + 1,
            'quiz_pending': 0,
            'quiz_retry_done': 0,
          });
        }
      }
    });
    return _findSession(sessionId);
  }
  /// 按排序结果每 3 词切分（末组可不足 3）。
  List<List<Word>> splitGroups(List<Word> words, {int groupSize = 3}) {
    final result = <List<Word>>[];
    for (var i = 0; i < words.length; i += groupSize) {
      final end = i + groupSize > words.length ? words.length : i + groupSize;
      result.add(words.sublist(i, end));
    }
    return result;
  }

  /// 可生成组数：上取整（空词池为 0）。
  int maxGroupsFor(List<Word> words, {int groupSize = 3}) {
    if (words.isEmpty) return 0;
    return (words.length + groupSize - 1) ~/ groupSize;
  }

  /// 创建学习会话（固定分组快照）。抛出 ArgumentError 校验。
  /// [startIndex] 为 1 起的未学词顺序起点（默认 1：从第 1 个未学词开始）。
  Future<StudySession> createStudySession({
    required int bookId,
    required int numGroups,
    required String studyDate,
    int startIndex = 1,
  }) async {
    if (numGroups <= 0) throw ArgumentError.value(numGroups, 'numGroups', 'must be positive');

    // 归档词库不允许新建会话
    final db = await _db.database;
    final bookRows = await db.query('books',
        columns: ['archived'], where: 'id = ?', whereArgs: [bookId], limit: 1);
    if (bookRows.isEmpty) throw StateError('book not found');
    if ((bookRows.first['archived'] as int? ?? 0) == 1) {
      throw StateError('archived book cannot create new session');
    }

    final allWords = await unlearnedWords(bookId);
    if (allWords.isEmpty) throw StateError('no unlearned words');
    if (startIndex < 1) {
      throw ArgumentError.value(startIndex, 'startIndex', 'must be >= 1');
    }
    final fromIndex = startIndex > allWords.length ? allWords.length : startIndex;
    final words = allWords.sublist(fromIndex - 1);
    final groups = splitGroups(words);
    if (numGroups > groups.length) {
      throw ArgumentError.value(
          numGroups, 'numGroups', 'exceeds available groups starting from word $fromIndex (${groups.length})');
    }

    final selectedGroups = groups.take(numGroups).toList();

    late int sessionId;
    final now = DateTime.now().toIso8601String();
    await _db.transaction((txn) async {
      sessionId = await txn.insert('study_sessions', {
        'book_id': bookId,
        'study_date': studyDate,
        'plan_groups': selectedGroups.length,
        'cur_group_index': 0,
        'phase': 'learning',
        'status': 0,
        'created_at': now,
      });
      for (var i = 0; i < selectedGroups.length; i++) {
        final groupId = await txn.insert('study_groups', {
          'session_id': sessionId,
          'seq': i,
          'status': 0,
          'step': 'cards',
        });
        for (var pos = 0; pos < selectedGroups[i].length; pos++) {
          await txn.insert('group_words', {
            'group_id': groupId,
            'word_id': selectedGroups[i][pos].id,
            'position': pos + 1,
            'quiz_pending': 0,
            'quiz_retry_done': 0,
          });
        }
      }
    });

    final s = await _findSession(sessionId);
    return s;
  }

  Future<StudySession> _findSession(int id) async {
    final db = await _db.database;
    final rows = await db.query('study_sessions', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw StateError('session #$id not found');
    return StudySession.fromMap(rows.first);
  }

  Future<StudyGroup> _findGroup(int id) async {
    final db = await _db.database;
    final rows = await db.query('study_groups', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) throw StateError('group #$id not found');
    return StudyGroup.fromMap(rows.first);
  }

  /// 卡片阶段完成：把组内 step 落库为 quiz:first:1（断点必须落库）。
  Future<void> markCardsDone(int groupId) async {
    final db = await _db.database;
    await db.update('study_groups', {'step': 'quiz:first:1'},
        where: 'id = ?', whereArgs: [groupId]);
  }

  /// 首次小测下一题 position：已答过 first 的最大的 +1。
  Future<int> nextFirstQuizPosition(int groupId) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT COALESCE(MAX(question_order), 0) + 1 AS n
      FROM group_quiz_attempts WHERE group_id = ? AND phase = 'first'
    ''', [groupId]);
    return rows.first['n'] as int;
  }

  /// 错题复查队列：quiz_pending=1 AND quiz_retry_done=0 按 position 升序。
  Future<List<GroupWord>> retryQueue(int groupId) async {
    final db = await _db.database;
    final rows = await db.query('group_words',
        where: 'group_id = ? AND quiz_pending = 1 AND quiz_retry_done = 0',
        whereArgs: [groupId], orderBy: 'position ASC');
    return rows.map(GroupWord.fromMap).toList();
  }

  /// 逐词答案记录（首次小测或错题复查共用一个答题事务）。
  Future<void> recordQuizAnswer({
    required int groupId,
    required int wordId,
    required int questionOrder,
    required String phase, // 'first' | 'retry'
    required bool correct,
    required String createdAt,
  }) async {
    await _db.transaction((txn) async {
      // 1. 插入 attempt
      await txn.insert('group_quiz_attempts', {
        'group_id': groupId,
        'word_id': wordId,
        'question_order': questionOrder,
        'attempt_no': (await _attemptNoFor(txn, groupId, wordId, phase)),
        'phase': phase,
        'selected_option': correct ? 'correct' : 'wrong',
        'correct_option': 'correct',
        'is_correct': correct ? 1 : 0,
        'created_at': createdAt,
      });

      // 2. 写 activity_log
      final wordRow = await txn.query('words',
          columns: ['book_id'], where: 'id = ?', whereArgs: [wordId], limit: 1);
      if (wordRow.isEmpty) throw StateError('word not found');
      await txn.insert('activity_logs', {
        'word_id': wordId,
        'date': DateUtils.format(DateTime.parse(createdAt)) ,
        'type': 'group_quiz',
        'result': correct ? 0 : 2,
        'created_at': createdAt,
      });

      // 3. 更新 group_words 标记
      if (phase == 'first') {
        if (!correct) {
          await txn.update('group_words', {'quiz_pending': 1},
              where: 'group_id = ? AND word_id = ?', whereArgs: [groupId, wordId]);
        } else if ((await _currentPending(txn, groupId, wordId)) == 1) {
          // 已存在的 pending 保持，仅复查阶段清零
        }
      } else {
        await txn.update('group_words', {'quiz_retry_done': 1, 'quiz_pending': 0},
            where: 'group_id = ? AND word_id = ?', whereArgs: [groupId, wordId]);
      }

      // 4. 推进 step
      await _advanceStep(txn, groupId, phase);
    });
  }

  Future<int> _attemptNoFor(Transaction txn, int groupId, int wordId, String phase) async {
    final rows = await txn.rawQuery('''
      SELECT COALESCE(MAX(attempt_no), 0) + 1 AS n
      FROM group_quiz_attempts WHERE group_id = ? AND word_id = ? AND phase = ?
    ''', [groupId, wordId, phase]);
    return rows.first['n'] as int;
  }

  Future<int> _currentPending(Transaction txn, int groupId, int wordId) async {
    final rows = await txn.query('group_words',
        columns: ['quiz_pending'], where: 'group_id = ? AND word_id = ?',
        whereArgs: [groupId, wordId], limit: 1);
    if (rows.isEmpty) return 0;
    return rows.first['quiz_pending'] as int? ?? 0;
  }

  /// 推进 step 状态机。
  Future<void> _advanceStep(Transaction txn, int groupId, String phase) async {
    if (phase == 'first') {
      final wordCount = await _wordCountInGroup(txn, groupId);
      final answered = await txn.rawQuery('''
        SELECT COUNT(*) c FROM group_quiz_attempts
        WHERE group_id = ? AND phase = 'first'
      ''', [groupId]);
      final answeredCount = answered.first['c'] as int;
      if (answeredCount >= wordCount) {
        // 首次小测完成：若有 pending 进入复查，否则组完成
        final pending = await txn.rawQuery('''
          SELECT COUNT(*) c FROM group_words
          WHERE group_id = ? AND quiz_pending = 1 AND quiz_retry_done = 0
        ''', [groupId]);
        if ((pending.first['c'] as int) > 0) {
          await txn.update('study_groups', {'step': 'quiz:retry:first'},
              where: 'id = ?', whereArgs: [groupId]);
        } else {
          await txn.update('study_groups', {'step': 'quiz:complete'},
              where: 'id = ?', whereArgs: [groupId]);
        }
      } else {
        await txn.update('study_groups', {'step': 'quiz:first:$answeredCount'},
            where: 'id = ?', whereArgs: [groupId]);
      }
      return;
    }

    // retry 阶段
    final retryRows = await txn.query('group_words',
        where: 'group_id = ? AND quiz_pending = 1 AND quiz_retry_done = 0',
        whereArgs: [groupId], orderBy: 'position ASC');
    if (retryRows.isEmpty) {
      await txn.update('study_groups', {'step': 'quiz:complete'},
          where: 'id = ?', whereArgs: [groupId]);
    } else {
      await txn.update('study_groups', {'step': 'quiz:retry:${retryRows.first['position']}'},
          where: 'id = ?', whereArgs: [groupId]);
    }
  }

  Future<int> _wordCountInGroup(Transaction txn, int groupId) async {
    final rows = await txn.rawQuery(
        'SELECT COUNT(*) c FROM group_words WHERE group_id = ?', [groupId]);
    return rows.first['c'] as int;
  }

  /// 幂等组完成事务。
  Future<GroupCompleteResult> completeGroup(int groupId) async {
    GroupCompleteResult? result;
    await _db.transaction((txn) async {
      // 1. 条件更新 0->1；返回影响行数
      final updated = await txn.update('study_groups', {'status': 1},
          where: 'id = ? AND status = 0', whereArgs: [groupId]);

      // 加载组信息
      final groupRows = await txn.query('study_groups',
          where: 'id = ?', whereArgs: [groupId], limit: 1);
      if (groupRows.isEmpty) throw StateError('group not found');
      final group = StudyGroup.fromMap(groupRows.first);
      final sessionRows = await txn.query('study_sessions',
          where: 'id = ?', whereArgs: [group.sessionId], limit: 1);
      final session = StudySession.fromMap(sessionRows.first);
      final studyDate = session.studyDate;
      final nextReview = DateUtils.addDays(studyDate, 1);

      final gwRows = await txn.query('group_words',
          where: 'group_id = ?', whereArgs: [groupId], orderBy: 'position ASC');
      final groupWords = gwRows.map(GroupWord.fromMap).toList();

      var newlyLearned = 0;
      for (final gw in groupWords) {
        // 2. 插入进度（冲突保护，不覆盖已有）
        final rc = await txn.insert('word_progress', {
          'word_id': gw.wordId,
          'status': 1,
          'first_learned_date': studyDate,
          'stage': 0,
          'next_review_date': nextReview,
          'review_count': 0,
          'correct_count': 0,
          'unclear_count': 0,
          'wrong_count': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);

        if (rc > 0) {
          newlyLearned++;
          // 5. 创建统一回顾任务（幂等）
          await txn.insert('daily_review_items', {
            'study_date': studyDate,
            'word_id': gw.wordId,
            'state': 'pending',
            'first_result': null,
            'retry_done': 0,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }

      // 完成组后续状态
      await txn.update('study_groups', {'step': 'done'},
          where: 'id = ?', whereArgs: [groupId]);
      await txn.update('study_sessions', {
        'cur_group_index': group.seq + 1,
        'phase': 'learning',
        'status': 0,
      }, where: 'id = ?', whereArgs: [session.id!]);

      // 6/7. 更新当日统计与学习日（幂等：learned_groups 条件累加、new_words 实际新增）
      await _bumpDailyStats(
        txn,
        date: studyDate,
        newWords: newlyLearned,
        learnedGroups: updated > 0 ? 1 : 0,
      );
      await _syncLearningDay(txn, studyDate);

      result = GroupCompleteResult(
        groupId: groupId,
        newlyLearnedWords: newlyLearned,
        newlyLearnedGroups: updated > 0 ? 1 : 0,
      );
    });
    return result!;
  }


  /// 按需生成下一组（不预设总量）：取未学词池中尚未被本会话占用的前 3 词建组。
  /// 无可用词时返回 null（表示词库已学完）。
  Future<StudyGroup?> nextGroupForSession(int sessionId) async {
    final db = await _db.database;
    final sessionRows = await db.query('study_sessions',
        where: 'id = ?', whereArgs: [sessionId], limit: 1);
    if (sessionRows.isEmpty) throw StateError('session not found');
    final session = StudySession.fromMap(sessionRows.first);

    final usedRows = await db.rawQuery('''
      SELECT gw.word_id FROM group_words gw
      JOIN study_groups g ON g.id = gw.group_id
      WHERE g.session_id = ?
    ''', [sessionId]);
    final usedIds = <int>{for (final r in usedRows) r['word_id'] as int};

    final unlearned = await unlearnedWords(session.bookId);
    final available = unlearned.where((w) => !usedIds.contains(w.id)).take(3).toList();
    if (available.isEmpty) return null;

    late StudyGroup created;
    await _db.transaction((txn) async {
      final seqRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(seq), -1) + 1 AS n FROM study_groups WHERE session_id = ?',
          [sessionId]);
      final seq = seqRows.first['n'] as int;
      final groupId = await txn.insert('study_groups', {
        'session_id': sessionId,
        'seq': seq,
        'status': 0,
        'step': 'cards',
      });
      for (var i = 0; i < available.length; i++) {
        await txn.insert('group_words', {
          'group_id': groupId,
          'word_id': available[i].id,
          'position': i + 1,
          'quiz_pending': 0,
          'quiz_retry_done': 0,
        });
      }
      await txn.update('study_sessions', {
        'plan_groups': session.planGroups + 1,
        'phase': 'learning',
        'status': 0,
      }, where: 'id = ?', whereArgs: [sessionId]);
      created = StudyGroup(id: groupId, sessionId: sessionId, seq: seq);
    });
    return created;
  }
  /// 追加学习组：创建组事务内 plan_revision+1 并重置完成标志。
  Future<StudyGroup> appendGroups({
    required int sessionId,
    required int extraGroups,
    required String studyDate,
  }) async {
    if (extraGroups <= 0) throw ArgumentError.value(extraGroups, 'extraGroups');

    final db = await _db.database;
    final sessionRows = await db.query('study_sessions',
        where: 'id = ?', whereArgs: [sessionId], limit: 1);
    if (sessionRows.isEmpty) throw StateError('session not found');
    final session = StudySession.fromMap(sessionRows.first);

    // 计算可追加组：会话已用词（所有组词）+ 未学词池剩余
    final usedWordIds = <int>{};
    final usedRows = await db.rawQuery('''
      SELECT gw.word_id FROM group_words gw
      JOIN study_groups g ON g.id = gw.group_id
      WHERE g.session_id = ?
    ''', [sessionId]);
    for (final r in usedRows) {
      usedWordIds.add(r['word_id'] as int);
    }

    final allUnlearned = await unlearnedWords(session.bookId);
    final available = allUnlearned.where((w) => !usedWordIds.contains(w.id)).toList();
    final groups = splitGroups(available);
    if (extraGroups > groups.length) {
      throw ArgumentError.value(extraGroups, 'extraGroups', 'exceeds available groups (${groups.length})');
    }

    int seqStart;
    final now = DateTime.now().toIso8601String();
    StudyGroup lastGroup = StudyGroup(id: 0, sessionId: sessionId, seq: 0);
    await _db.transaction((txn) async {
      final seqRows = await txn.rawQuery(
          'SELECT COALESCE(MAX(seq), -1) + 1 AS n FROM study_groups WHERE session_id = ?',
          [sessionId]);
      seqStart = seqRows.first['n'] as int;

      // 重置完成标志（追加组重新锁定统一回顾）
      await _resetCompletionFlags(txn, studyDate);

      for (var i = 0; i < extraGroups; i++) {
        final groupId = await txn.insert('study_groups', {
          'session_id': sessionId,
          'seq': seqStart + i,
          'status': 0,
          'step': 'cards',
        });
        final ws = groups[i];
        for (var pos = 0; pos < ws.length; pos++) {
          await txn.insert('group_words', {
            'group_id': groupId,
            'word_id': ws[pos].id,
            'position': pos + 1,
            'quiz_pending': 0,
            'quiz_retry_done': 0,
          });
        }
        lastGroup = StudyGroup(id: groupId, sessionId: sessionId, seq: seqStart + i);
      }

      // 计划组数增加 + plan_revision +1
      await txn.update('study_sessions', {
        'plan_groups': session.planGroups + extraGroups,
        'phase': 'learning',
        'status': 0,
      }, where: 'id = ?', whereArgs: [sessionId]);

      await txn.rawUpdate('''
        INSERT INTO daily_learning_days (study_date, plan_revision, updated_at)
        VALUES (?, COALESCE((SELECT plan_revision FROM daily_learning_days WHERE study_date = ?), 0) + 1,
                ?)
        ON CONFLICT(study_date) DO UPDATE SET
          plan_revision = daily_learning_days.plan_revision + 1,
          updated_at = excluded.updated_at
      ''', [studyDate, studyDate, now]);
    });
    return lastGroup;
  }

  Future<void> _resetCompletionFlags(Transaction txn, String date) async {
    final now = DateTime.now().toIso8601String();
    await txn.rawUpdate('''
      INSERT INTO daily_learning_days (study_date, plan_revision, planned_groups, all_groups_done, review_done, all_done, updated_at)
      VALUES (?, 1, 0, 0, 0, 0, ?)
      ON CONFLICT(study_date) DO UPDATE SET
        all_groups_done = 0,
        review_done = 0,
        all_done = 0,
        updated_at = excluded.updated_at
    ''', [date, now]);
  }

  Future<void> _bumpDailyStats(
    Transaction txn, {
    required String date,
    int newWords = 0,
    int learnedGroups = 0,
  }) async {
    if (newWords == 0 && learnedGroups == 0) return;
    final rows = await txn.query('daily_stats', columns: ['new_words', 'learned_groups'],
        where: 'date = ?', whereArgs: [date], limit: 1);
    if (rows.isEmpty) {
      await txn.insert('daily_stats', {
        'date': date,
        'new_words': newWords,
        'reviewed_words': 0,
        'learned_groups': learnedGroups,
        'all_done': 0,
      });
    } else {
      final nw = (rows.first['new_words'] as int? ?? 0) + newWords;
      final lg = (rows.first['learned_groups'] as int? ?? 0) + learnedGroups;
      await txn.update('daily_stats', {'new_words': nw, 'learned_groups': lg},
          where: 'date = ?', whereArgs: [date]);
    }
  }

  Future<void> _syncLearningDay(Transaction txn, String date) async {
    // 汇总：所有未归档词库会话的当日完成状态
    final rows = await txn.rawQuery('''
      SELECT
        COALESCE(SUM((SELECT COUNT(*) FROM study_groups g
                      WHERE g.session_id = s.id AND g.status = 1)), 0) AS done_groups
      FROM study_sessions s
      JOIN books b ON b.id = s.book_id
      WHERE s.study_date = ? AND b.archived = 0
    ''', [date]);
    final doneGroups = rows.first['done_groups'] as int;
    final allGroupsDone = doneGroups > 0;

    final reviewDoneRows = await txn.query('daily_learning_days',
        columns: ['review_done'], where: 'study_date = ?', whereArgs: [date], limit: 1);
    final reviewDone = reviewDoneRows.isNotEmpty ? (reviewDoneRows.first['review_done'] as int? ?? 0) : 0;

    final now = DateTime.now().toIso8601String();
    await txn.rawUpdate('''
      INSERT INTO daily_learning_days (study_date, plan_revision, planned_groups, all_groups_done, review_done, all_done, updated_at)
      VALUES (?, COALESCE((SELECT plan_revision FROM daily_learning_days WHERE study_date = ?), 0), ?, ?, ?, ?, ?)
      ON CONFLICT(study_date) DO UPDATE SET
        planned_groups = excluded.planned_groups,
        all_groups_done = excluded.all_groups_done,
        all_done = CASE WHEN excluded.all_groups_done = 1 AND daily_learning_days.review_done = 1 THEN 1 ELSE 0 END,
        updated_at = excluded.updated_at
    ''', [date, date, doneGroups, allGroupsDone ? 1 : 0, reviewDone, (allGroupsDone && reviewDone == 1) ? 1 : 0, now]);

    final statDone = allGroupsDone && reviewDone == 1;
    await txn.rawUpdate('''
      UPDATE daily_stats SET all_done = ? WHERE date = ?
    ''', [statDone ? 1 : 0, date]);
  }

  Future<void> setReviewDoneFlag({required String studyDate}) async {
    final now = DateTime.now().toIso8601String();
    await _db.transaction((txn) async {
      await txn.rawUpdate('''
        UPDATE daily_learning_days
        SET review_done = 1,
            all_done = CASE WHEN all_groups_done = 1 THEN 1 ELSE 0 END,
            updated_at = ?
        WHERE study_date = ?
      ''', [now, studyDate]);
      final rows = await txn.query('daily_learning_days',
          columns: ['all_done'], where: 'study_date = ?', whereArgs: [studyDate], limit: 1);
      final allDone = rows.isNotEmpty ? (rows.first['all_done'] as int? ?? 0) : 0;
      await txn.rawUpdate('UPDATE daily_stats SET all_done = ? WHERE date = ?',
          [allDone, studyDate]);
    });
  }

  /// 指定日期未完成会话。
  Future<List<StudySession>> openSessionsOn(String studyDate) async {
    final db = await _db.database;
    final rows = await db.query('study_sessions',
        where: 'study_date = ? AND status = 0', whereArgs: [studyDate],
        orderBy: 'id ASC');
    return rows.map(StudySession.fromMap).toList();
  }

  /// 所有未完成会话（按日期倒序）。
  Future<List<StudySession>> openSessionsAll() async {
    final db = await _db.database;
    final rows = await db.query('study_sessions',
        where: 'status = 0', orderBy: 'study_date DESC, id ASC');
    return rows.map(StudySession.fromMap).toList();
  }

  /// 会话详情（含组列表）。
  Future<StudySession> sessionDetail(int sessionId) async {
    final s = await _findSession(sessionId);
    return s;
  }

  /// 会话的所有组。
  Future<List<StudyGroup>> groupsForSession(int sessionId) async {
    final db = await _db.database;
    final rows = await db.query('study_groups',
        where: 'session_id = ?', whereArgs: [sessionId], orderBy: 'seq ASC');
    return rows.map(StudyGroup.fromMap).toList();
  }

  /// 查询未完成组（用于恢复入口）。
  Future<StudyGroup?> openGroupOfSession(int sessionId) async {
    final db = await _db.database;
    final rows = await db.query('study_groups',
        columns: ['id'], where: 'session_id = ?', whereArgs: [sessionId], limit: 1);
    if (rows.isEmpty) return null;
    return _findGroup(rows.first['id'] as int);
  }
  Future<void> updateSessionStatus(int sessionId, int status) async {
    final db = await _db.database;
    await db.update('study_sessions', {'status': status},
        where: 'id = ?', whereArgs: [sessionId]);
  }
  /// 组内单词快照（按 position 升序）。
  Future<List<GroupWord>> groupWords(int groupId) async {
    final db = await _db.database;
    final rows = await db.query('group_words',
        where: 'group_id = ?', whereArgs: [groupId], orderBy: 'position ASC');
    return rows.map(GroupWord.fromMap).toList();
  }

  /// 组的全部单词实体（按组内 position 升序），用于学习页卡片展示。
  Future<List<Word>> wordsOfGroup(int groupId) async {
    final db = await _db.database;
    final rows = await db.rawQuery('''
      SELECT w.*
      FROM group_words gw
      JOIN words w ON w.id = gw.word_id
      WHERE gw.group_id = ?
      ORDER BY gw.position ASC
    ''', [groupId]);
    return rows.map(Word.fromMap).toList();
  }
}