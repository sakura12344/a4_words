/// 组内单词快照。position 1..3。quiz_pending: 首次小测答错标记；quiz_retry_done: 错题复查已完成
class GroupWord {
  final int groupId;
  final int wordId;
  final int position;
  final int quizPending;
  final int quizRetryDone;

  const GroupWord({
    required this.groupId,
    required this.wordId,
    required this.position,
    this.quizPending = 0,
    this.quizRetryDone = 0,
  });

  GroupWord copyWith({
    int? groupId,
    int? wordId,
    int? position,
    int? quizPending,
    int? quizRetryDone,
  }) {
    return GroupWord(
      groupId: groupId ?? this.groupId,
      wordId: wordId ?? this.wordId,
      position: position ?? this.position,
      quizPending: quizPending ?? this.quizPending,
      quizRetryDone: quizRetryDone ?? this.quizRetryDone,
    );
  }

  factory GroupWord.fromMap(Map<String, dynamic> map) {
    return GroupWord(
      groupId: map['group_id'] as int,
      wordId: map['word_id'] as int,
      position: map['position'] as int,
      quizPending: map['quiz_pending'] as int? ?? 0,
      quizRetryDone: map['quiz_retry_done'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'group_id': groupId,
      'word_id': wordId,
      'position': position,
      'quiz_pending': quizPending,
      'quiz_retry_done': quizRetryDone,
    };
  }
}