import 'package:flutter/material.dart' hide DateUtils;
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../models/word.dart';
import '../models/word_progress.dart';
import '../services/review_service.dart';
import '../services/schedule_service.dart';
import '../utils/date_utils.dart';
import '../widgets/word_def_view.dart';

/// 正式复习会话页：认识/不认识二选一，不认识时直接显示释义。
class ReviewSessionPage extends StatefulWidget {
  final List<Map<String, dynamic>> words;
  const ReviewSessionPage({super.key, required this.words});

  @override
  State<ReviewSessionPage> createState() => _ReviewSessionPageState();
}

class _ReviewSessionPageState extends State<ReviewSessionPage> {
  late final ReviewService _service;
  int _index = 0;
  bool _revealed = false;
  bool _showNext = false;
  bool _answering = false;
  String? _error;
  int _passCount = 0;

  int _forgotCount = 0;

  List<Map<String, dynamic>> get _items => widget.words;
  Map<String, dynamic> get _current => _items[_index];
  Word get _word => _current['word'] as Word;

  @override
  void initState() {
    super.initState();
    _service = Provider.of<ReviewService>(context, listen: false);
  }

  Future<void> _answerPass() async {
    if (_answering || _revealed) return;
    setState(() { _answering = true; });
    try {
      await _service.answer(
        wordId: _word.id!,
        eval: ReviewResult.pass,
        today: DateUtils.today(),
        createdAt: DateTime.now().toIso8601String(),
      );
      _passCount++;
      await _goNext();
    } catch (e) {
      setState(() { _error = e.toString(); _answering = false; });
    }
  }

  void _revealForForgot() {
    if (_answering || _revealed) return;
    setState(() { _revealed = true; _showNext = true; });
  }

  Future<void> _commitForgot() async {
    if (_answering) return;
    setState(() { _answering = true; });
    try {
      await _service.answer(
        wordId: _word.id!,
        eval: ReviewResult.forgot,
        today: DateUtils.today(),
        createdAt: DateTime.now().toIso8601String(),
      );
      _forgotCount++;
      await _goNext();
    } catch (e) {
      setState(() { _error = e.toString(); _answering = false; });
    }
  }

  Future<void> _goNext() async {
    if (!mounted) return;
    if (_index + 1 >= _items.length) {
      setState(() { _revealed = true; _answering = false; });
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder: (_) => AlertDialog(
          title: const Text('本轮复习完成'),
          content: Text('认识 $_passCount · 不认识 $_forgotCount'),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                context.pop();
              },
              child: const Text('完成'),
            ),
          ],
        ),
      );
      return;
    }
    setState(() {
      _index++;
      _revealed = false;
      _showNext = false;
      _answering = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('复习 ${_index + 1}/${_items.length}')),
      body: _items.isEmpty
          ? const Center(child: Text('没有待复习单词'))
          : _error != null
              ? Center(child: Text(_error!))
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Expanded(
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text('第 ${_index + 1} 词',
                                        style: theme.textTheme.labelMedium?.copyWith(
                                            color: theme.colorScheme.onSurfaceVariant)),
                                    const Spacer(),
                                    _stageChip(_current['progress'] as WordProgress),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: WordDefView(
                                      word: _word,
                                      mode: _revealed ? DefMode.full : DefMode.posOnly,
                                      fontSize: 22,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_showNext)
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: _answering ? null : _commitForgot,
                            child: const Text('下一个'),
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _resultButton(
                                label: '不认识',
                                icon: Icons.close,
                                color: theme.colorScheme.error,
                                onTap: _revealForForgot,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _resultButton(
                                label: '认识',
                                icon: Icons.check,
                                color: Colors.green,
                                onTap: _answerPass,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _resultButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _answering ? null : onTap,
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

  Widget _stageChip(WordProgress progress) {
    final theme = Theme.of(context);
    final label = progress.status == ProgressStatus.mastered
        ? '已掌握'
        : '阶段 ${progress.stage + 1}/6';
    return Chip(
      label: Text(label, style: theme.textTheme.labelSmall),
      visualDensity: VisualDensity.compact,
    );
  }
}
