class Word {
  final int? id;
  final int bookId;
  final String word;
  final String wordNorm;
  final String? phonetic;
  final String? example;
  final String defsRaw;
  final int? srcGroup;
  final String? srcTime;
  final int? srcSeq;
  final int importOrder;
  final String? rawJson;

  const Word({
    this.id,
    required this.bookId,
    required this.word,
    this.wordNorm = '',
    this.phonetic,
    this.example,
    required this.defsRaw,
    this.srcGroup,
    this.srcTime,
    this.srcSeq,
    required this.importOrder,
    this.rawJson,
  });

  factory Word.fromMap(Map<String, dynamic> map) {
    return Word(
      id: map['id'] as int?,
      bookId: map['book_id'] as int,
      word: map['word'] as String,
      wordNorm: map['word_norm'] as String? ?? '',
      phonetic: map['phonetic'] as String?,
      example: map['example'] as String?,
      defsRaw: map['defs_raw'] as String,
      srcGroup: map['src_group'] as int?,
      srcTime: map['src_time'] as String?,
      srcSeq: map['src_seq'] as int?,
      importOrder: map['import_order'] as int,
      rawJson: map['raw_json'] as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'book_id': bookId,
      'word': word,
      'word_norm': wordNorm,
      'phonetic': phonetic,
      'example': example,
      'defs_raw': defsRaw,
      'src_group': srcGroup,
      'src_time': srcTime,
      'src_seq': srcSeq,
      'import_order': importOrder,
      'raw_json': rawJson,
    };
  }
}