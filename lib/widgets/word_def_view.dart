import 'package:flutter/material.dart';
import '../models/word.dart';
import '../models/word_def.dart';
import '../data/repositories/word_repository.dart';

/// 释义展示模式
enum DefMode {
  full, // 全显（学习卡片）
  covered, // 全遮盖（复习卡片）
  independent, // 逐条显隐
  posOnly, // 只显示词性（统一回顾）
}

/// 单词释义 Widget：支持全显/遮盖/逐条显隐；数据来自 word_defs。
class WordDefView extends StatefulWidget {
  final Word word;
  final DefMode mode;
  final double fontSize;

  const WordDefView({
    super.key,
    required this.word,
    this.mode = DefMode.full,
    this.fontSize = 16,
  });

  @override
  State<WordDefView> createState() => _WordDefViewState();
}

class _WordDefViewState extends State<WordDefView> {
  List<WordDef>? _defs;
  final Set<int> _revealed = {}; // independent 模式下逐条显隐

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final defs = await WordRepository().defsForWord(widget.word.id!);
    if (!mounted) return;
    setState(() => _defs = defs);
  }

  void clearReveal() {
    if (_revealed.isNotEmpty) {
      setState(_revealed.clear);
    }
  }

  @override
  void didUpdateWidget(covariant WordDefView old) {
    super.didUpdateWidget(old);
    if (old.word.id != widget.word.id) {
      _revealed.clear();
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final defs = _defs ?? const <WordDef>[];
    return _buildWords(defs, theme);
  }

  Widget _buildWords(List<WordDef> defs, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.word.word,
            style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold, fontSize: widget.fontSize)),
        const SizedBox(height: 4),
        if (widget.word.phonetic?.isNotEmpty == true)
          Text(widget.word.phonetic!,
              style: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.primary)),
        const SizedBox(height: 8),
        if (_defs == null)
          Text('释义加载中…', style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.outline))
        else if (defs.isEmpty)
          Text(widget.word.defsRaw.trim().isEmpty ? '（无释义）' : widget.word.defsRaw.trim(),
              style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline))
        else
          for (var i = 0; i < defs.length; i++)
            _buildDefRow(defs[i], i, theme),
        if ((widget.mode == DefMode.full || widget.mode == DefMode.posOnly) &&
            (widget.word.example?.trim().isNotEmpty ?? false)) ...[
          const SizedBox(height: 12),
          Text(widget.word.example!.trim(),
              style: theme.textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: theme.colorScheme.onSurfaceVariant)),
        ],
      ],
    );
  }

  Widget _buildDefRow(WordDef def, int index, ThemeData theme) {
    final visible = switch (widget.mode) {
      DefMode.full => true,
      DefMode.covered => false,
      DefMode.independent => _revealed.contains(index) || _revealed.contains(def.seq),
      DefMode.posOnly => false,
    };

    final showPos = widget.mode == DefMode.posOnly || widget.mode == DefMode.covered || visible;
    final blurred = widget.mode == DefMode.covered && !visible;
    final pos = def.pos;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!showPos)
            _coverBox(theme, width: 48)
          else if (pos != null && pos.isNotEmpty) ...[
            Text(pos,
                style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600)),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: GestureDetector(
              onTap: widget.mode == DefMode.independent
                  ? () {
                      setState(() {
                        if (_revealed.contains(index)) {
                          _revealed.remove(index);
                        } else {
                          _revealed.clear();
                          _revealed.add(index);
                        }
                      });
                    }
                  : null,
              child: blurred || !visible
                  ? _coverBox(theme)
                  : Text(def.meaning,
                      style: theme.textTheme.bodyLarge),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverBox(ThemeData theme, {double width = 48}) {
    return Container(
      width: width,
      height: 22,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}