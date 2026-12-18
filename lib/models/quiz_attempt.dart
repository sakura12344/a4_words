/// 组内四选一小测答题记录。phase: first / retry
class QuizAttempt {
  final int? id;
  final int groupId;
  final int wordId;
  final int questionOrder;
  final int attemptNo;
  final String phase;
  final String? selectedOption;
  final String? correctOption;
  final int isCorrect;
  final String createdAt;

  const QuizAttempt({
    this.id,
    required this.groupId,
    required this.wordId,
    required this.questionOrder,
    required this.attemptNo,
    required this.phase,
    this.selectedOption,
    this.correctOption,
    this.isCorrect = 0,
    required this.createdAt,
  });

  factory QuizAttempt.fromMap(Map<String, dynamic> map) {
    return QuizAttempt(
      id: map['id'] as int?,
      groupId: map['group_id'] as int,
      wordId: map['word_id'] as int,
      questionOrder: map['question_order'] as int,
      attemptNo: map['attempt_no'] as int,
      phase: map['phase'] as String,
      selectedOption: map['selected_option'] as String?,
      correctOption: map['correct_option'] as String?,
      isCorrect: map['is_correct'] as int? ?? 0,
      createdAt: map['created_at'] as String,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'group_id': groupId,
      'word_id': wordId,
      'question_order': questionOrder,
      'attempt_no': attemptNo,
      'phase': phase,
      'selected_option': selectedOption,
      'correct_option': correctOption,
      'is_correct': isCorrect,
      'created_at': createdAt,
    };
  }
}