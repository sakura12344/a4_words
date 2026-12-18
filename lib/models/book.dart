class Book {
  final int? id;
  final String name;
  final String? description;
  final String? srcFormat;
  final String? rawJson;
  final String importedAt;
  final bool archived;

  const Book({
    this.id,
    required this.name,
    this.description,
    this.srcFormat,
    this.rawJson,
    required this.importedAt,
    this.archived = false,
  });

  Book copyWith({
    int? id,
    String? name,
    String? description,
    String? srcFormat,
    String? rawJson,
    String? importedAt,
    bool? archived,
  }) {
    return Book(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      srcFormat: srcFormat ?? this.srcFormat,
      rawJson: rawJson ?? this.rawJson,
      importedAt: importedAt ?? this.importedAt,
      archived: archived ?? this.archived,
    );
  }

  factory Book.fromMap(Map<String, dynamic> map) {
    return Book(
      id: map['id'] as int?,
      name: map['name'] as String,
      description: map['description'] as String?,
      srcFormat: map['src_format'] as String?,
      rawJson: map['raw_json'] as String?,
      importedAt: map['imported_at'] as String,
      archived: (map['archived'] as int? ?? 0) == 1,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'description': description,
      'src_format': srcFormat,
      'raw_json': rawJson,
      'imported_at': importedAt,
      'archived': archived ? 1 : 0,
    };
  }
}