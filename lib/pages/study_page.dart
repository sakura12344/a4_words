import 'package:flutter/material.dart' hide DateUtils;
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../app/router.dart';
import '../data/db_helper.dart';
import '../models/book.dart';
import '../models/study_group.dart';
import '../models/study_session.dart';
import '../models/word.dart';
import '../services/schedule_service.dart';
import '../services/study_service.dart';
import '../utils/date_utils.dart';

class StudyPage extends StatefulWidget {
  const StudyPage({super.key});

  @override
  State<StudyPage> createState() => _StudyPageState();
}

class _StudyPageState extends State<StudyPage> {
  List<Book> _books = [];
  bool _loading = true;
  int? _selectedBookId;
  int _maxGroups = 0;
  bool _creating = false;
  String? _error;
  bool _hasOpenToday = false;
  bool _groupsDoneToday = false;

  List<Word> _words = [];
  int _startIndex = 1;
  final TextEditingController _startController = TextEditingController(text: '1');

  @override
  void initState() {
    super.initState();
    _startController.addListener(_onStartChanged);
    _refresh();
  }

  @override
  void dispose() {
    _startController.dispose();
    super.dispose();
  }

  void _onStartChanged() {
    final raw = _startController.text.trim();
    final value = int.tryParse(raw);
    if (value == null || value < 1) return;
    _applyStartIndex(value);
  }

  void _applyStartIndex(int start) {
    if (_words.isEmpty) return;
    final fromIndex = start > _words.length ? _words.length : start;
    final svc = Provider.of<StudyService>(context, listen: false);
    final available = _words.sublist(fromIndex - 1);
    final maxGroups = svc.maxGroupsFor(available);
    if (maxGroups == _maxGroups && _startIndex == fromIndex) return;
    setState(() {
      _startIndex = fromIndex;
      _maxGroups = maxGroups;
    });
  }

  Future<void> _refresh() async {
    final db = DbHelper.instance;
    setState(() => _loading = true);
    try {
      final rows = await db.database.then((d) => d.query('books',
          where: 'archived = 0', orderBy: 'id ASC'));
      final books = rows.map(Book.fromMap).toList();
      final today = DateUtils.today();

      if (!mounted) return;
      final studyService = Provider.of<StudyService>(context, listen: false);
      final openToday = await studyService.openSessionsOn(today);
      _hasOpenToday = openToday.isNotEmpty;

      final doneGroupRows = await db.database.then((d) => d.rawQuery('''
        SELECT COUNT(*) AS c FROM study_groups g
        JOIN study_sessions s ON s.id = g.session_id
        JOIN books b ON b.id = s.book_id
        WHERE s.study_date = ? AND g.status = 1 AND b.archived = 0
      ''', [today]));
      _groupsDoneToday = (doneGroupRows.first['c'] as int? ?? 0) > 0;

      setState(() => _books = books);
      if (_selectedBookId != null) {
        await _loadWords(_selectedBookId!);
      } else if (books.isNotEmpty) {
        await _selectBook(books.first);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _selectBook(Book book) async {
    setState(() => _selectedBookId = book.id);
    await _loadWords(book.id!);
  }

  Future<void> _loadWords(int bookId) async {
    final svc = Provider.of<StudyService>(context, listen: false);
    final words = await svc.unlearnedWords(bookId);
    if (!mounted) return;
    setState(() {
      _words = words;
      _startIndex = 1;
      _startController.text = '1';
      _maxGroups = svc.maxGroupsFor(words);
    });
  }

  Future<void> _refreshWords() async {
    if (_selectedBookId == null) return;
    await _loadWords(_selectedBookId!);
  }

  String _dateString(DateTime d) {
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }
  Widget _confirmRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
  Future<void> _backfillRecords() async {
    final svc = Provider.of<StudyService>(context, listen: false);
    if (_selectedBookId == null) return;
    final book = _books.firstWhere((b) => b.id == _selectedBookId);
    final allWords = await svc.unlearnedWords(_selectedBookId!);
    if (!mounted) return;
    final maxCount = allWords.length;
    if (maxCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该词库已没有未学词可补录')),
      );
      return;
    }
    var initialCount = _startIndex > 1 && _startIndex <= maxCount ? _startIndex - 1 : 30;
    if (initialCount < 1) initialCount = 1;
    if (initialCount > maxCount) initialCount = maxCount;

    var draftCount = initialCount;
    var draftDate = DateTime.now();
    var result = await showDialog<_BackfillParams>(
      context: context,
      builder: (_) => _BackfillDialog(
        bookName: book.name,
        maxCount: maxCount,
        initialCount: draftCount,
        initialDate: draftDate,
      ),
    );
    while (result != null) {
      if (!mounted) return;
      draftCount = result.count;
      draftDate = result.date;
      final date = _dateString(draftDate);

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final theme = Theme.of(ctx);
          return AlertDialog(
            title: const Text('请再次确认补录信息'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _confirmRow('词库', '《${book.name}》'),
                _confirmRow('补录词数', '$draftCount 个'),
                _confirmRow('学习日期', date),
                _confirmRow('复习起点', DateUtils.addDays(date, kReviewDays.first)),
                const SizedBox(height: 12),
                Text('补录后这些词会标记为「已学」，写入该学习日的记录并排入复习计划，操作不可撤销。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('返回修改'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('确定补录'),
              ),
            ],
          );
        },
      );
      if (confirmed == true) break;
      if (!mounted) return;
      result = await showDialog<_BackfillParams>(
        context: context,
        builder: (_) => _BackfillDialog(
          bookName: book.name,
          maxCount: maxCount,
          initialCount: draftCount,
          initialDate: draftDate,
        ),
      );
    }
    if (result == null || !mounted) return;

    final count = draftCount;
    final date = _dateString(draftDate);
    setState(() => _creating = true);
    try {
      final insertedCount = await svc.backfillLearned(
        bookId: _selectedBookId!,
        count: count,
        studyDate: date,
      );
      if (!mounted) return;
      await _refreshWords();
      if (!mounted) return;
      refreshAllState(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已补录 $insertedCount 个已学记录')),
      );
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }


  Future<void> _startStudy() async {
    if (_selectedBookId == null) return;
    setState(() => _creating = true);
    try {
      final svc = Provider.of<StudyService>(context, listen: false);
      final session = await svc.startDaySession(
        bookId: _selectedBookId!,
        numWords: 3,
        startIndex: _startIndex,
        studyDate: DateUtils.today(),
      );
      if (!mounted) return;
      await context.push(AppRoutes.studySession,
          extra: {'sessionId': session.id});
      _refresh();
      if (mounted) refreshAllState(context);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _continueSession(int sessionId) async {
    if (!mounted) return;
    await context.push(AppRoutes.studySession, extra: {'sessionId': sessionId});
    _refresh();
    if (mounted) refreshAllState(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('学习')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!),
                      ),
                    ),
                  if (_hasOpenToday)
                    _continueCard(theme),
                  if (_groupsDoneToday)
                    Card(
                      color: theme.colorScheme.tertiaryContainer,
                      child: ListTile(
                        leading: const Icon(Icons.fact_check_outlined),
                        title: const Text('今日新学可回顾'),
                        subtitle: const Text('进行统一回顾（计划组已全部完成）'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await context.push(AppRoutes.dailyReview);
                          if (context.mounted) { refreshAllState(context); _refresh(); }
                        },
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text('选择词库', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (_books.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('暂无未归档词库，请在设置页导入 JSON 词库。',
                            style: theme.textTheme.bodyMedium),
                      ),
                    )
                  else
                    _bookList(theme),
                  const SizedBox(height: 12),
                  Card(
                    color: theme.colorScheme.secondaryContainer,
                    child: ListTile(
                      leading: const Icon(Icons.history_edu_outlined),
                      title: const Text('补录已学记录'),
                      subtitle: const Text('之前已经背过的词，补进复习计划（不必再当新词学一遍）'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _backfillRecords,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_selectedBookId != null) ...[
                    Text('本次学习起点（按未学词顺序）',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _startController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: '从第几个未学词开始学习',
                        helperText: '当前共 ${_words.length} 个未学词 · 起点为第 $_startIndex 个',
                      ),
                    ),
                    Card(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '不预设数量：每 3 个词为一组，学完一组自动接下一组，想停随时退出，学多少算多少。',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _creating || _words.isEmpty ? null : _startStudy,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(_creating ? '创建中…' : '开始学习'),
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _continueCard(ThemeData theme) {
    // 展示最近一个未完成会话入口
    final svc = Provider.of<StudyService>(context, listen: false);
    return FutureBuilder(
      future: svc.openSessionsOn(DateUtils.today()),
      builder: (context, snapshot) {
        final sessions = snapshot.data ?? const [];
        if (sessions.isEmpty) return const SizedBox.shrink();
        final s = sessions.last;
        return Card(
          color: theme.colorScheme.secondaryContainer,
          child: FutureBuilder<List<StudyGroup>>(
            future: svc.groupsForSession(s.id!),
            builder: (context, groupSnap) {
              final groups = groupSnap.data ?? const <StudyGroup>[];
              final done =
                  groups.where((g) => g.status == 1).length;
              final total = s.planGroups;
              final posLabel = _positionLabel(s, groups);
              return ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('继续上次未完成学习'),
                subtitle: Text('已完成 $done/$total 组 · $posLabel'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _continueSession(s.id!),
              );
            },
          ),
        );
      },
    );
  }

  String _positionLabel(StudySession s, List<StudyGroup> groups) {
    if (groups.isEmpty) return '尚未开始';
    final curIndex = s.curGroupIndex;
    final current = groups.where((g) => g.seq == curIndex).firstOrNull;
    if (current == null) {
      if (curIndex >= groups.length) return '全部组已完成';
      return '尚未开始';
    }
    final groupNo = current.seq + 1;
    final step = current.step;
    if (step == 'done') {
      return '第 $groupNo 组已完成';
    }
    if (step == 'cards' || step.isEmpty) {
      return '在第 $groupNo 组 · 卡片浏览';
    }
    if (step == 'quiz:complete') {
      return '在第 $groupNo 组 · 小测待完成';
    }
    if (step.startsWith('quiz:first:')) {
      final n = int.tryParse(step.split(':').last) ?? 1;
      return '在第 $groupNo 组 · 第 $n 词小测';
    }
    if (step.startsWith('quiz:retry:')) {
      final n = int.tryParse(step.split(':').last) ?? 1;
      return '在第 $groupNo 组 · 第 $n 词错题复查';
    }
    return '在第 $groupNo 组';
  }

  Widget _bookList(ThemeData theme) {
    return Column(
      children: [
        for (final b in _books)
          Card(
            child: RadioListTile<int>(
              value: b.id!,
              groupValue: _selectedBookId,
              onChanged: (v) => v != null ? _selectBook(b) : null,
              title: Text(b.name),
              subtitle: b.description != null && b.description!.isNotEmpty
                  ? Text(b.description!, maxLines: 1, overflow: TextOverflow.ellipsis)
                  : null,
            ),
          ),
      ],
    );
  }
}

class _BackfillParams {
  final int count;
  final DateTime date;
  const _BackfillParams({required this.count, required this.date});
}

class _BackfillDialog extends StatefulWidget {
  final String bookName;
  final int maxCount;
  final int initialCount;
  final DateTime initialDate;

  const _BackfillDialog({
    required this.bookName,
    required this.maxCount,
    required this.initialCount,
    required this.initialDate,
  });

  @override
  State<_BackfillDialog> createState() => _BackfillDialogState();
}

class _BackfillDialogState extends State<_BackfillDialog> {
  late final TextEditingController _countController;
  late int _count;
  late DateTime _date;

  @override
  void initState() {
    super.initState();
    _count = widget.initialCount;
    _date = widget.initialDate;
    _countController = TextEditingController(text: _count.toString());
    _countController.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _countController.dispose();
    super.dispose();
  }

  void _submit() {
    final count = _parsedCount();
    Navigator.of(context).pop(_BackfillParams(count: count, date: _date));
  }

  int _parsedCount() {
    final value = int.tryParse(_countController.text.trim());
    if (value == null) return _count;
    if (value < 1) return 1;
    if (value > widget.maxCount) return widget.maxCount;
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('补录已学记录'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('词库《${widget.bookName}》当前未学词共 ${widget.maxCount} 个。'),
            const SizedBox(height: 12),
            TextField(
              keyboardType: TextInputType.number,
              controller: _countController,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: '已背过的词数（从词库第 1 个未学词起连续补录）',
                helperText: '最多 ${widget.maxCount} 个',
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('默认学习日期（无原始时间时使用）'),
              subtitle: Text(
                  '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}'),
              trailing: const Icon(Icons.calendar_month),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                );
                if (picked != null && mounted) {
                  setState(() => _date = picked);
                }
              },
            ),
            const SizedBox(height: 4),
            Text('将补录 ${_parsedCount()} 个词；复习顺序：首学日次日开始按 1/2/4/7/15/30 天推进',
                style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('确认补录'),
        ),
      ],
    );
  }
}