/// 学习进度。status: 0 未学 / 1 已学待首次复习(stage=0) / 2 复习中(stage>=1 未毕业) / 3 已掌握
class WordProgress {
  final int wordId;
  final int status;
  final String? firstLearnedDate;
  final int stage;
  final String? nextReviewDate;
  final String? lastReviewDate;
  final int reviewCount;
  final int correctCount;
  final int unclearCount;
  final int wrongCount;
  final String? masteredDate;

  const WordProgress({
    required this.wordId,
    this.status = 0,
    this.firstLearnedDate,
    this.stage = 0,
    this.nextReviewDate,
    this.lastReviewDate,
    this.reviewCount = 0,
    this.correctCount = 0,
    this.unclearCount = 0,
    this.wrongCount = 0,
    this.masteredDate,
  });

  WordProgress copyWith({
    int? status,
    String? firstLearnedDate,
    int? stage,
    String? nextReviewDate,
    String? lastReviewDate,
    int? reviewCount,
    int? correctCount,
    int? unclearCount,
    int? wrongCount,
    String? masteredDate,
  }) {
    return WordProgress(
      wordId: wordId,
      status: status ?? this.status,
      firstLearnedDate: firstLearnedDate ?? this.firstLearnedDate,
      stage: stage ?? this.stage,
      nextReviewDate: nextReviewDate ?? this.nextReviewDate,
      lastReviewDate: lastReviewDate ?? this.lastReviewDate,
      reviewCount: reviewCount ?? this.reviewCount,
      correctCount: correctCount ?? this.correctCount,
      unclearCount: unclearCount ?? this.unclearCount,
      wrongCount: wrongCount ?? this.wrongCount,
      masteredDate: masteredDate ?? this.masteredDate,
    );
  }

  bool get isMastered => status == 3;
  bool get isLearning => status == 1;
  bool get isReviewing => status == 2;

  factory WordProgress.fromMap(Map<String, dynamic> map) {
    return WordProgress(
      wordId: map['word_id'] as int,
      status: map['status'] as int? ?? 0,
      firstLearnedDate: map['first_learned_date'] as String?,
      stage: map['stage'] as int? ?? 0,
      nextReviewDate: map['next_review_date'] as String?,
      lastReviewDate: map['last_review_date'] as String?,
      reviewCount: map['review_count'] as int? ?? 0,
      correctCount: map['correct_count'] as int? ?? 0,
      unclearCount: map['unclear_count'] as int? ?? 0,
      wrongCount: map['wrong_count'] as int? ?? 0,
      masteredDate: map['mastered_date'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'word_id': wordId,
      'status': status,
      'first_learned_date': firstLearnedDate,
      'stage': stage,
      'next_review_date': nextReviewDate,
      'last_review_date': lastReviewDate,
      'review_count': reviewCount,
      'correct_count': correctCount,
      'unclear_count': unclearCount,
      'wrong_count': wrongCount,
      'mastered_date': masteredDate,
    };
  }
}