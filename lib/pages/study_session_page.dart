import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../models/study_group.dart';
import '../models/word.dart';
import '../services/study_service.dart';
import '../app/router.dart';
import '../widgets/word_def_view.dart';

/// 会话阶段
enum _SessionPhase { cards, quiz, groupDone, allDone }

/// 学习会话页：卡片全显 → 组内回顾（词+词性，释义遮蔽自评） → 错词复查 → 组完成 → 下一组。
class StudySessionPage extends StatefulWidget {
  final int sessionId;
  const StudySessionPage({super.key, required this.sessionId});

  @override
  State<StudySessionPage> createState() => _StudySessionPageState();
}

class _StudySessionPageState extends State<StudySessionPage> {
  late final StudyService _service;

  bool _loading = true;
  String? _error;

  List<StudyGroup> _groups = [];
  int _groupSeq = 0; // 当前组 seq
  List<Word> _wordsInGroup = [];
  final PageController _cardController = PageController();
  int _cardIndex = 0;
  String _step = 'cards'; // cards / quiz:first:n / quiz:retry:n / quiz:complete / done

  _SessionPhase get _phase {
    if (_step == 'done') return _SessionPhase.allDone;
    if (_step == 'quiz:complete') return _SessionPhase.groupDone;
    return _SessionPhase.cards;
  }

  bool _completing = false;

  @override
  void initState() {
    super.initState();
    _service = Provider.of<StudyService>(context, listen: false);
    _init();
  }

  @override
  void dispose() {
    _cardController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    setState(() { _loading = true; _error = null; });
    try {
      final session = await _service.sessionDetail(widget.sessionId);
      var all = await _service.groupsForSession(widget.sessionId);
      if (all.isEmpty) throw StateError('该会话没有分组');
      final curIdx = session.curGroupIndex;
      var current = all.where((g) => g.seq == curIdx).firstOrNull;
      if (current == null || current.step == 'done') {
        final created = await _service.nextGroupForSession(widget.sessionId);
        if (created == null) {
          _groups = all;
          final lastDone = all.where((g) => g.step == 'done').lastOrNull ?? all.last;
          await _loadGroup(lastDone);
          return;
        }
        all = await _service.groupsForSession(widget.sessionId);
        current = created;
      }
      _groups = all;
      await _loadGroup(current);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadGroup(StudyGroup group) async {
    _groupSeq = group.seq;
    _wordsInGroup = await _service.wordsOfGroup(group.id!);
    _cardIndex = 0;
    if (_cardController.hasClients) _cardController.jumpToPage(0);
    setState(() {
      _step = group.step == 'done' ? 'quiz:complete' : 'cards';
    });
  }

  Future<void> _completeGroup() async {
    setState(() => _completing = true);
    try {
      final group = _groups.firstWhere((g) => g.seq == _groupSeq);
      await _service.completeGroup(group.id!);
      if (!mounted) return;
      setState(() => _completing = false);
      final choice = await context.push<Object>(AppRoutes.dailyReview);
      if (!mounted) return;
      refreshAllState(context);
      if (choice == 'exit') {
        context.pop();
        return;
      }
      if (choice == true) {
        await _nextGroup();
      }
    } catch (e) {
      setState(() { _error = e.toString(); _completing = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('组内学习')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_phase) {
      case _SessionPhase.cards:
      case _SessionPhase.quiz:
        return _cardsView();
      case _SessionPhase.groupDone:
        return _groupDoneView();
      case _SessionPhase.allDone:
        return _groupDoneView(allDone: true);
    }
  }

  Widget _progressHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          Text('第 ${_groupSeq + 1}/${_groups.length} 组',
              style: Theme.of(context).textTheme.titleSmall),
        ],
      ),
    );
  }

  Widget _cardsView() {
    if (_wordsInGroup.isEmpty) {
      return Center(child: Text('本组没有单词', style: Theme.of(context).textTheme.bodyLarge));
    }

    final theme = Theme.of(context);
    final isLast = _cardIndex >= _wordsInGroup.length - 1;
    return Column(
      children: [
        _progressHeader(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              Text('本组单词一览（释义全部展开）',
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
              const Spacer(),
              Text('${_cardIndex + 1}/${_wordsInGroup.length}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        Expanded(
          child: PageView.builder(
            controller: _cardController,
            itemCount: _wordsInGroup.length,
            onPageChanged: (i) => setState(() => _cardIndex = i),
            itemBuilder: (context, i) {
              final w = _wordsInGroup[i];
              return Card(
                margin: const EdgeInsets.all(16),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SingleChildScrollView(
                    child: Center(child: WordDefView(word: w, mode: DefMode.full, fontSize: 20)),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: isLast ? (_completing ? null : _completeGroup) : _nextCard,
              child: Text(isLast ? '学完这组' : '下一个'),
            ),
          ),
        ),
      ],
    );
  }

  void _nextCard() {
    if (_cardIndex >= _wordsInGroup.length - 1) return;
    _cardController.animateToPage(
      _cardIndex + 1,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  Widget _groupDoneView({bool allDone = false}) {
    final theme = Theme.of(context);
    return Column(
      children: [
        _progressHeader(),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(allDone ? Icons.celebration : Icons.check_circle,
                      size: 72,
                      color: allDone ? Colors.orange : Colors.green),
                  const SizedBox(height: 16),
                  Text(
                      allDone ? '词库已学完' : '第 ${_groupSeq + 1} 组已完成',
                      style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text(
                    allDone
                        ? '本词库已全部学完，可以去复习了。'
                        : '本组 ${_wordsInGroup.length} 个词已学完，回顾完成后会自动进入下一组。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _completing ? null : _nextGroup,
              child: const Text('继续'),
            ),
          ),
        ),
      ],
    );
  }
  Future<void> _nextGroup() async {
    final maxSeq = _groups.isEmpty
        ? -1
        : _groups.map((g) => g.seq).reduce((a, b) => a > b ? a : b);
    if (_groupSeq + 1 <= maxSeq) {
      final next = _groups.firstWhere((g) => g.seq == _groupSeq + 1);
      setState(() { _step = 'cards'; _groupSeq = next.seq; });
      await _loadGroup(next);
      return;
    }
    final created = await _service.nextGroupForSession(widget.sessionId);
    if (created == null) {
      setState(() => _step = 'done');
      return;
    }
    _groups = await _service.groupsForSession(widget.sessionId);
    setState(() { _step = 'cards'; _groupSeq = created.seq; });
    await _loadGroup(created);
  }
}
