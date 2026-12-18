/// 每日学习日：当日计划组总量、计划修订版本和完成状态。
class DailyLearningDay {
  final String studyDate;
  final int planRevision;
  final int plannedGroups;
  final int allGroupsDone;
  final int reviewDone;
  final int allDone;
  final String updatedAt;

  const DailyLearningDay({
    required this.studyDate,
    this.planRevision = 0,
    this.plannedGroups = 0,
    this.allGroupsDone = 0,
    this.reviewDone = 0,
    this.allDone = 0,
    required this.updatedAt,
  });

  DailyLearningDay copyWith({
    String? studyDate,
    int? planRevision,
    int? plannedGroups,
    int? allGroupsDone,
    int? reviewDone,
    int? allDone,
    String? updatedAt,
  }) {
    return DailyLearningDay(
      studyDate: studyDate ?? this.studyDate,
      planRevision: planRevision ?? this.planRevision,
      plannedGroups: plannedGroups ?? this.plannedGroups,
      allGroupsDone: allGroupsDone ?? this.allGroupsDone,
      reviewDone: reviewDone ?? this.reviewDone,
      allDone: allDone ?? this.allDone,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory DailyLearningDay.fromMap(Map<String, dynamic> map) {
    return DailyLearningDay(
      studyDate: map['study_date'] as String,
      planRevision: map['plan_revision'] as int? ?? 0,
      plannedGroups: map['planned_groups'] as int? ?? 0,
      allGroupsDone: map['all_groups_done'] as int? ?? 0,
      reviewDone: map['review_done'] as int? ?? 0,
      allDone: map['all_done'] as int? ?? 0,
      updatedAt: map['updated_at'] as String,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'study_date': studyDate,
      'plan_revision': planRevision,
      'planned_groups': plannedGroups,
      'all_groups_done': allGroupsDone,
      'review_done': reviewDone,
      'all_done': allDone,
      'updated_at': updatedAt,
    };
  }
}