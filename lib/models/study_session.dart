/// 学习会话。phase: learning / daily_review / done
class StudySession {
  final int? id;
  final int bookId;
  final String studyDate;
  final int planGroups;
  final int curGroupIndex;
  final String phase;
  final int status;
  final String createdAt;

  const StudySession({
    this.id,
    required this.bookId,
    required this.studyDate,
    required this.planGroups,
    this.curGroupIndex = 0,
    this.phase = 'learning',
    this.status = 0,
    required this.createdAt,
  });

  StudySession copyWith({
    int? id,
    int? bookId,
    String? studyDate,
    int? planGroups,
    int? curGroupIndex,
    String? phase,
    int? status,
    String? createdAt,
  }) {
    return StudySession(
      id: id ?? this.id,
      bookId: bookId ?? this.bookId,
      studyDate: studyDate ?? this.studyDate,
      planGroups: planGroups ?? this.planGroups,
      curGroupIndex: curGroupIndex ?? this.curGroupIndex,
      phase: phase ?? this.phase,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  factory StudySession.fromMap(Map<String, dynamic> map) {
    return StudySession(
      id: map['id'] as int?,
      bookId: map['book_id'] as int,
      studyDate: map['study_date'] as String,
      planGroups: map['plan_groups'] as int,
      curGroupIndex: map['cur_group_index'] as int? ?? 0,
      phase: map['phase'] as String? ?? 'learning',
      status: map['status'] as int? ?? 0,
      createdAt: map['created_at'] as String,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'book_id': bookId,
      'study_date': studyDate,
      'plan_groups': planGroups,
      'cur_group_index': curGroupIndex,
      'phase': phase,
      'status': status,
      'created_at': createdAt,
    };
  }
}