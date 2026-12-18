import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../data/db_helper.dart';
import '../models/word_def.dart';
import '../utils/date_utils.dart';

/// 导入报告
class ImportReport {
  final String bookName;
  final int addedWords;
  final int duplicateSkipped;
  final int formatErrors;
  final List<String> errors;

  const ImportReport({
    required this.bookName,
    this.addedWords = 0,
    this.duplicateSkipped = 0,
    this.formatErrors = 0,
    this.errors = const [],
  });
}

/// 解析后的词条（保留原始字段信息，无损）
class ParsedWordEntry {
  final String word;
  final String? phonetic;
  final String? example;
  final dynamic defsRaw; // 原始 defs 值（字符串/数组/对象数组）
  final int? srcGroup;
  final String? srcTime;
  final int? srcSeq;
  final String rawJson; // 该单词对象原始 JSON
  final String? error;

  const ParsedWordEntry({
    required this.word,
    this.phonetic,
    this.example,
    this.defsRaw,
    this.srcGroup,
    this.srcTime,
    this.srcSeq,
    required this.rawJson,
    this.error,
  });
}

/// 词库级解析结果
class ParsedBookEntry {
  final String name;
  final String? description;
  final String? srcFormat;
  final String rawJson;
  final List<ParsedWordEntry> words;

  const ParsedBookEntry({
    required this.name,
    this.description,
    this.srcFormat,
    required this.rawJson,
    required this.words,
  });
}

/// JSON 导入服务：解析、无损保存、标准化判重、报告。
class ImportService {
  final DbHelper _db;

  ImportService({DbHelper? db}) : _db = db ?? DbHelper.instance;

  /// 解析 JSON 字符串 -> 词库级条目列表。
  ///
  /// 支持：
  /// - 顶层数组：旧数组格式，词库名取自文件（默认 "Imported"）。
  /// - 顶层对象：新对象格式，含 name/description/words。
  /// 返回多个词库条目（对象格式只可能一个；调用方可传默认词库名）。
  List<ParsedBookEntry> parse(String jsonText, {String fallbackName = 'Imported'}) {
    final decoded = jsonDecode(jsonText);
    if (decoded is List) {
      final words = <ParsedWordEntry>[];
      for (var i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is Map<String, dynamic>) {
          final e = _parseEntry(item, i);
          words.add(e);
        } else {
          words.add(ParsedWordEntry(
            word: '',
            rawJson: jsonEncode(item),
            error: 'item #$i is not an object',
          ));
        }
      }
      return [
        ParsedBookEntry(
          name: fallbackName,
          rawJson: jsonText,
          words: words,
        ),
      ];
    }

    if (decoded is Map<String, dynamic>) {
      final name = (decoded['name'] as String?)?.trim();
      final wordsRaw = decoded['words'];
      final words = <ParsedWordEntry>[];
      if (wordsRaw is List) {
        for (var i = 0; i < wordsRaw.length; i++) {
          final item = wordsRaw[i];
          if (item is Map<String, dynamic>) {
            words.add(_parseEntry(item, i));
          } else {
            words.add(ParsedWordEntry(
              word: '',
              rawJson: jsonEncode(item),
              error: 'words[$i] is not an object',
            ));
          }
        }
      }
      return [
        ParsedBookEntry(
          name: (name == null || name.isEmpty) ? fallbackName : name,
          description: decoded['description'] as String?,
          srcFormat: decoded['src_format']?.toString(),
          rawJson: jsonText,
          words: words,
        ),
      ];
    }

    throw const FormatException('Unsupported JSON top-level type');
  }

  ParsedWordEntry _parseEntry(Map<String, dynamic> item, int index) {
    final word = item['word'];
    final rawJson = jsonEncode(item);
    if (word is! String || word.trim().isEmpty) {
      return ParsedWordEntry(
        word: '',
        rawJson: rawJson,
        error: 'word missing or empty at #$index',
      );
    }

    // src_time 按原始值转成可逆字符串；原始类型仍保留在 rawJson
    String? timeStr;
    final time = item['time'];
    if (time != null) {
      timeStr = time is String ? time : jsonEncode(time);
    }

    return ParsedWordEntry(
      word: word,
      phonetic: item['phonetic']?.toString(),
      example: item['example']?.toString(),
      defsRaw: item['defs'],
      srcGroup: _asInt(item['group']),
      srcTime: timeStr,
      srcSeq: _asInt(item['seq']),
      rawJson: rawJson,
    );
  }

  int? _asInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is double) return value.isFinite ? value.toInt() : null;
    if (value is String) {
      final t = value.trim();
      if (t.isEmpty) return null;
      final asInt = int.tryParse(t);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(t);
      if (asDouble != null && asDouble.isFinite) return asDouble.toInt();
    }
    return null;
  }

  /// 释义结构化解析：返回解析条目列表。
  /// 空数组/空字符串/无法解析的 defs 计入格式错误（返回 null 表示错误）。
  List<WordDef>? parseDefs(int wordId, dynamic defs) {
    if (defs == null) return null;
    if (defs is String) {
      final t = defs.trim();
      if (t.isEmpty) return null;
      final lines = t.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      final result = <WordDef>[];
      var seq = 0;
      for (final line in lines) {
        final parsed = _parseDefLine(line);
        if (parsed == null) {
          result.add(WordDef(wordId: wordId, pos: null, meaning: line, seq: seq++));
        } else {
          result.add(WordDef(wordId: wordId, pos: parsed.$1, meaning: parsed.$2, seq: seq++));
        }
      }
      return result.isEmpty ? null : result;
    }
    if (defs is List) {
      if (defs.isEmpty) return null;
      final result = <WordDef>[];
      var seq = 0;
      for (final item in defs) {
        if (item is String) {
          final t = item.trim();
          if (t.isEmpty) continue;
          final parsed = _parseDefLine(t);
          if (parsed == null) {
            result.add(WordDef(wordId: wordId, pos: null, meaning: t, seq: seq++));
          } else {
            result.add(WordDef(wordId: wordId, pos: parsed.$1, meaning: parsed.$2, seq: seq++));
          }
        } else if (item is Map<String, dynamic>) {
          final pos = item['pos']?.toString();
          final meaning = item['meaning'];
          if (meaning == null) return null; // 缺少 meaning 属于无法解析
          result.add(WordDef(wordId: wordId, pos: pos, meaning: meaning.toString(), seq: seq++));
        } else {
          // 其他类型计入格式错误
          return null;
        }
      }
      return result.isEmpty ? null : result;
    }
    // 对象等未知类型 -> 不可解析
    return null;
  }

  /// 识别词性 token。形如 "n. 苹果"、"v."；未识别返回 null（整段作为 meaning）。
  (String?, String)? _parseDefLine(String line) {
    final m = RegExp(r'^([a-zA-Z]+\.?)\s+(.+)$').firstMatch(line);
    if (m == null) return null;
    final pos = m.group(1)!;
    final meaning = m.group(2)!.trim();
    if (meaning.isEmpty) return (pos, line);
    return (pos, meaning);
  }

  /// defs_raw 的存储值：源值若是 json 值类型则编码为字符串
  String encodeDefsRaw(dynamic defs) {
    if (defs == null) return '';
    if (defs is String) return defs;
    return jsonEncode(defs);
  }

  /// 执行导入（新格式对象或数组）。返回报告。
  Future<ImportReport> importJson(String jsonText, {String fallbackName = 'Imported'}) async {
    final parsed = parse(jsonText, fallbackName: fallbackName);
    var report = const ImportReport(bookName: '');
    for (final bookEntry in parsed) {
      report = await _importBook(bookEntry);
    }
    return report;
  }

  Future<ImportReport> _importBook(ParsedBookEntry entry) async {
    final formats = <String>[];
    for (final w in entry.words) {
      if (w.error != null) formats.add(w.error!);
    }
    final validWords = entry.words.where((w) => w.error == null).toList();

    var report = ImportReport(
      bookName: entry.name,
      formatErrors: entry.words.length - validWords.length,
      errors: [...formats],
    );

    // 无有效词条：跳过
    if (validWords.isEmpty) {
      return report;
    }

    try {
      await _db.transaction((txn) async {
        // 1. 查找或创建词库（必须在事务内查询，避免同连接外层查询等待自身锁）
        final existingRows = await txn.query('books',
            columns: ['id'], where: 'name = ?', whereArgs: [entry.name], limit: 1);
        final bookId = existingRows.isEmpty
            ? await _insertBook(txn, entry)
            : existingRows.first['id'] as int;

        // 2. 一次性读取该词库已存在的 word_norm，内存判重
        final existingNormRows = await txn.query('words',
            columns: ['word_norm'], where: 'book_id = ?', whereArgs: [bookId]);
        final seenNorm = <String>{
          for (final r in existingNormRows) r['word_norm'] as String? ?? ''
        };

        // 3. 组装待插入批次（跳过重复与批内重复）
        var dup = 0;
        var startOrder = await _nextImportOrderInTxn(txn, bookId);
        final wordRows = <Map<String, Object?>>[];
        final defsRawList = <dynamic>[];
        for (final parsedWord in validWords) {
          final norm = parsedWord.word.trim().toLowerCase();
          if (seenNorm.contains(norm)) {
            dup++;
            continue;
          }
          seenNorm.add(norm);
          wordRows.add({
            'book_id': bookId,
            'word': parsedWord.word,
            'word_norm': norm,
            'phonetic': parsedWord.phonetic,
            'example': parsedWord.example,
            'defs_raw': encodeDefsRaw(parsedWord.defsRaw),
            'src_group': parsedWord.srcGroup,
            'src_time': parsedWord.srcTime,
            'src_seq': parsedWord.srcSeq,
            'import_order': startOrder + wordRows.length,
            'raw_json': parsedWord.rawJson,
          });
          defsRawList.add(parsedWord.defsRaw);
        }

        // 4. 批量插入 words（单次往返）
        final added = wordRows.length;
        if (wordRows.isNotEmpty) {
          final batch = txn.batch();
          for (final row in wordRows) {
            batch.insert('words', row);
          }
          await batch.commit(noResult: true);

          // 5. 批量插入 word_defs：按插入顺序回读 word id
          final insertedRows = await txn.query('words',
              columns: ['id', 'import_order'],
              where: 'book_id = ? AND import_order >= ?',
              whereArgs: [bookId, startOrder]);
          final idByOrder = <int, int>{
            for (final r in insertedRows)
              r['import_order'] as int: r['id'] as int
          };
          final defBatch = txn.batch();
          var defCount = 0;
          for (var i = 0; i < wordRows.length; i++) {
            final order = wordRows[i]['import_order'] as int;
            final wordId = idByOrder[order];
            if (wordId == null) continue;
            final defs = parseDefs(wordId, defsRawList[i]);
            if (defs == null) continue;
            for (final d in defs) {
              defBatch.insert('word_defs', d.toMap()..remove('id'));
              defCount++;
            }
          }
          if (defCount > 0) {
            await defBatch.commit(noResult: true);
          }
        }

        report = ImportReport(
          bookName: entry.name,
          addedWords: added,
          duplicateSkipped: dup,
          formatErrors: report.formatErrors,
          errors: report.errors,
        );
      });
    } on Exception catch (e) {
      report = ImportReport(
        bookName: entry.name,
        addedWords: 0,
        duplicateSkipped: 0,
        formatErrors: report.formatErrors,
        errors: ['database error: $e'],
      );
    }
    return report;
  }

  Future<int> _insertBook(Transaction txn, ParsedBookEntry entry) async {
    final id = await txn.insert('books', {
      'name': entry.name,
      'description': entry.description,
      'src_format': entry.srcFormat,
      'raw_json': entry.rawJson,
      'imported_at': DateUtils.today(),
      'archived': 0,
    });
    return id;
  }

  Future<int> _nextImportOrderInTxn(Transaction txn, int bookId) async {
    final rows = await txn.rawQuery(
        'SELECT COALESCE(MAX(import_order), -1) + 1 AS n FROM words WHERE book_id = ?', [bookId]);
    return rows.first['n'] as int;
  }


}