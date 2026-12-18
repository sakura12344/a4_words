/// 活动日志。type: learn / group_quiz / daily_review / review。result: 0 认识/对，1 模糊，2 不认识/错
class ActivityLog {
  final int? id;
  final int wordId;
  final String date;
  final String type;
  final int? stageBefore;
  final int? stageAfter;
  final int? result;
  final String createdAt;

  const ActivityLog({
    this.id,
    required this.wordId,
    required this.date,
    required this.type,
    this.stageBefore,
    this.stageAfter,
    this.result,
    required this.createdAt,
  });

  factory ActivityLog.fromMap(Map<String, dynamic> map) {
    return ActivityLog(
      id: map['id'] as int?,
      wordId: map['word_id'] as int,
      date: map['date'] as String,
      type: map['type'] as String,
      stageBefore: map['stage_before'] as int?,
      stageAfter: map['stage_after'] as int?,
      result: map['result'] as int?,
      createdAt: map['created_at'] as String,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'word_id': wordId,
      'date': date,
      'type': type,
      'stage_before': stageBefore,
      'stage_after': stageAfter,
      'result': result,
      'created_at': createdAt,
    };
  }
}