/// 当日新学统一回顾词条。state: pending / retry_pending / done
class DailyReviewItem {
  final String studyDate;
  final int wordId;
  final String state;
  final int? firstResult;
  final int retryDone;

  const DailyReviewItem({
    required this.studyDate,
    required this.wordId,
    this.state = 'pending',
    this.firstResult,
    this.retryDone = 0,
  });

  DailyReviewItem copyWith({
    String? studyDate,
    int? wordId,
    String? state,
    int? firstResult,
    int? retryDone,
  }) {
    return DailyReviewItem(
      studyDate: studyDate ?? this.studyDate,
      wordId: wordId ?? this.wordId,
      state: state ?? this.state,
      firstResult: firstResult ?? this.firstResult,
      retryDone: retryDone ?? this.retryDone,
    );
  }

  factory DailyReviewItem.fromMap(Map<String, dynamic> map) {
    return DailyReviewItem(
      studyDate: map['study_date'] as String,
      wordId: map['word_id'] as int,
      state: map['state'] as String? ?? 'pending',
      firstResult: map['first_result'] as int?,
      retryDone: map['retry_done'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'study_date': studyDate,
      'word_id': wordId,
      'state': state,
      'first_result': firstResult,
      'retry_done': retryDone,
    };
  }
}