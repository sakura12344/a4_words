import 'package:flutter/material.dart' hide DateUtils;
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../data/repositories/word_repository.dart';
import '../models/daily_review_item.dart';
import '../models/word.dart';
import '../services/daily_review_service.dart';
import '../services/schedule_service.dart';
import '../utils/date_utils.dart';
import '../widgets/word_def_view.dart';

/// 统一回顾模式
enum _DrMode { first, retry }

/// 今日新学统一回顾页：四选一 → 首次答错入队 → 复查。
class DailyReviewPage extends StatefulWidget {
  const DailyReviewPage({super.key});

  @override
  State<DailyReviewPage> createState() => _DailyReviewPageState();
}

class _DailyReviewPageState extends State<DailyReviewPage> {
  late final DailyReviewService _service;
  final WordRepository _words = WordRepository();

  bool _loading = true;
  String? _error;

  String get _today => DateUtils.today();

  List<DailyReviewItem> _pending = [];
  List<Word> _wordCache = [];

  _DrMode _mode = _DrMode.first;
  int _pos = 0; // 当前队列下标（first 队列按 word_id 升序；retry 队列独立）
  List<DailyReviewItem> _retryQueue = [];
  int _retryIndex = 0;
  bool _revealed = false;
  bool _exiting = false;

  Word _itemWord(DailyReviewItem item) =>
      _wordCache.firstWhere((w) => w.id == item.wordId,
          orElse: () => Word(bookId: 0, word: '?', defsRaw: '(缺失)', importOrder: 0));

  @override
  void initState() {
    super.initState();
    _service = Provider.of<DailyReviewService>(context, listen: false);
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final all = await _service.allItemsOn(_today);
      final ids = all.map((e) => e.wordId).toList();
      final wordList = <Word>[];
      for (final id in ids) {
        final w = await _words.findById(id);
        if (w != null) wordList.add(w);
      }
      final queue = all.where((e) => wordList.any((w) => w.id == e.wordId)).toList();
      setState(() {
        _pending = queue;
        _wordCache = wordList;
        _pos = 0;
        _mode = _DrMode.first;
        _retryQueue = [];
        _retryIndex = 0;
        _revealed = false;
      });

      if (queue.isEmpty) {
        await _service.finalizeIfComplete(_today);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  bool get _finished => _pending.isEmpty && _retryQueue.isEmpty;

  DailyReviewItem get _currentItem {
    if (_mode == _DrMode.first) {
      if (_pos < 0 || _pos >= _pending.length) {
        throw StateError('review index out of range');
      }
      return _pending[_pos];
    }
    if (_retryIndex < 0 || _retryIndex >= _retryQueue.length) {
      throw StateError('review index out of range');
    }
    return _retryQueue[_retryIndex];
  }

  Word get _currentWord => _itemWord(_currentItem);

  void _reveal() {
    if (_revealed) return;
    setState(() => _revealed = true);
  }

  Future<void> _answer(int result) async {
    final item = _currentItem;
    try {
      if (_mode == _DrMode.first) {
        await _service.answerFirst(
          studyDate: _today,
          wordId: item.wordId,
          result: result,
          createdAt: DateTime.now().toIso8601String(),
        );
        final correct = result == QuizResultCode.correct;
        if (!correct) {
          // 首次答错入 retry 队列
          await _service.pendingItemsOn(_today);
          setState(() {
            _mode = _DrMode.retry;
            _retryQueue = [item];
            _retryIndex = 0;
            _revealed = false;
          });
          return;
        }
      } else {
        await _service.answerRetry(
          studyDate: _today,
          wordId: item.wordId,
          result: result,
          createdAt: DateTime.now().toIso8601String(),
        );
        setState(() { _retryIndex++; _revealed = false; });
        if (_retryIndex >= _retryQueue.length) {
          // 复查队列完成，跳回首次队列
          await _afterRetryDone();
        }
        return;
      }

      if (_mode == _DrMode.first) {
        setState(() {
          _pending = _pending.where((e) => e.wordId != item.wordId).toList();
          _pos = 0;
          _revealed = false;
        });
        if (_pending.isEmpty && _retryQueue.isEmpty) {
          await _service.finalizeIfComplete(_today);
        }
      }
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _afterRetryDone() async {
    if (!mounted) return;
    setState(() { _retryQueue = []; _retryIndex = 0; _mode = _DrMode.first; _revealed = false; });
    await _reloadRemaining();
  }

  Future<void> _reloadRemaining() async {
    final remaining = await _service.pendingItemsOn(_today);
    if (!mounted) return;
    if (remaining.isEmpty) {
      await _service.finalizeIfComplete(_today);
      if (!mounted) return;
      setState(() { _pending = []; _pos = 0; });
      return;
    }
    setState(() {
      _pending = remaining;
      _pos = 0;
      _revealed = false;
    });
  }

  void _popExit() {
    if (_exiting) return;
    _exiting = true;
    context.pop('exit');
  }

  void _popContinue() {
    if (_exiting) return;
    _exiting = true;
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _popExit();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_mode == _DrMode.retry ? '今日统一回顾 · 复查' : '今日统一回顾'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _popExit,
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_error!))
                : _finished
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.fact_check_outlined, size: 56, color: Colors.green),
                            const SizedBox(height: 12),
                            Text('今日统一回顾已完成', style: theme.textTheme.titleLarge),
                            const SizedBox(height: 8),
                            Text('即将进入下一组',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant)),
                            const SizedBox(height: 16),
                            FilledButton(onPressed: _popContinue, child: const Text('继续')),
                          ],
                        ),
                      )
                    : _card(theme),
      ),
    );
  }

  Widget _card(ThemeData theme) {
    final all = _mode == _DrMode.first ? _pending.length : _retryQueue.length;
    final idx = _mode == _DrMode.first ? _pos : _retryIndex;
    final word = _currentWord;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Text('第 ${idx + 1}/$all 个',
                  style: theme.textTheme.labelMedium),
              const Spacer(),
              if (_mode == _DrMode.retry)
                Chip(
                  label: Text('复查',
                      style: theme.textTheme.labelSmall),
                  backgroundColor: Colors.orange.withValues(alpha: 0.2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Center(
                        child: WordDefView(
                            word: word,
                            mode: _revealed ? DefMode.full : DefMode.posOnly,
                            fontSize: 22),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text('统一回顾不改变正式复习进度',
              style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          if (_revealed)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => _answer(QuizResultCode.wrong),
                child: const Text('下一个'),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: _btn('不认识', Icons.close, theme.colorScheme.error, onTap: _reveal),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _btn('认识', Icons.check, Colors.green,
                      onTap: () => _answer(QuizResultCode.correct)),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _btn(String label, IconData icon, Color color, {required VoidCallback onTap}) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
