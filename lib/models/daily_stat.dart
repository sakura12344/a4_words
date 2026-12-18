/// 每日统计快照。day_snapshot：事务维护。
class DailyStat {
  final String date;
  final int newWords;
  final int reviewedWords;
  final int learnedGroups;
  final int allDone;

  const DailyStat({
    required this.date,
    this.newWords = 0,
    this.reviewedWords = 0,
    this.learnedGroups = 0,
    this.allDone = 0,
  });

  DailyStat copyWith({
    String? date,
    int? newWords,
    int? reviewedWords,
    int? learnedGroups,
    int? allDone,
  }) {
    return DailyStat(
      date: date ?? this.date,
      newWords: newWords ?? this.newWords,
      reviewedWords: reviewedWords ?? this.reviewedWords,
      learnedGroups: learnedGroups ?? this.learnedGroups,
      allDone: allDone ?? this.allDone,
    );
  }

  factory DailyStat.fromMap(Map<String, dynamic> map) {
    return DailyStat(
      date: map['date'] as String,
      newWords: map['new_words'] as int? ?? 0,
      reviewedWords: map['reviewed_words'] as int? ?? 0,
      learnedGroups: map['learned_groups'] as int? ?? 0,
      allDone: map['all_done'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'date': date,
      'new_words': newWords,
      'reviewed_words': reviewedWords,
      'learned_groups': learnedGroups,
      'all_done': allDone,
    };
  }
}