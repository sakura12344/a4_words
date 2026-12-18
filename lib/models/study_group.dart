/// 学习组。status: 0 未完成 / 1 已完成。step: cards / quiz:first:n / quiz:retry:n / quiz:complete / done
class StudyGroup {
  final int? id;
  final int sessionId;
  final int seq;
  final int status;
  final String step;

  const StudyGroup({
    this.id,
    required this.sessionId,
    required this.seq,
    this.status = 0,
    this.step = 'cards',
  });

  StudyGroup copyWith({
    int? id,
    int? sessionId,
    int? seq,
    int? status,
    String? step,
  }) {
    return StudyGroup(
      id: id ?? this.id,
      sessionId: sessionId ?? this.sessionId,
      seq: seq ?? this.seq,
      status: status ?? this.status,
      step: step ?? this.step,
    );
  }

  factory StudyGroup.fromMap(Map<String, dynamic> map) {
    return StudyGroup(
      id: map['id'] as int?,
      sessionId: map['session_id'] as int,
      seq: map['seq'] as int,
      status: map['status'] as int? ?? 0,
      step: map['step'] as String? ?? 'cards',
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'session_id': sessionId,
      'seq': seq,
      'status': status,
      'step': step,
    };
  }
}