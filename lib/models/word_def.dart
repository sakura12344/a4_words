class WordDef {
  final int? id;
  final int wordId;
  final String? pos;
  final String meaning;
  final int seq;

  const WordDef({
    this.id,
    required this.wordId,
    this.pos,
    required this.meaning,
    required this.seq,
  });

  factory WordDef.fromMap(Map<String, dynamic> map) {
    return WordDef(
      id: map['id'] as int?,
      wordId: map['word_id'] as int,
      pos: map['pos'] as String?,
      meaning: map['meaning'] as String,
      seq: map['seq'] as int,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'word_id': wordId,
      'pos': pos,
      'meaning': meaning,
      'seq': seq,
    };
  }
}