import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/stats_service.dart';
import '../state/calendar_state.dart';

/// 日历页：月视图（复习/新学/打卡标记）+ 选中日复习列表。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final s = context.read<CalendarState>();
    try {
      await s.loadMonth();
      final now = DateTime.now();
      final y = now.year.toString().padLeft(4, '0');
      final m = now.month.toString().padLeft(2, '0');
      final d = now.day.toString().padLeft(2, '0');
      s.selectDate('$y-$m-$d');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('学习日历')),
      body: RefreshIndicator(
        onRefresh: () async {
          final s = context.read<CalendarState>();
          try {
            await s.loadMonth();
          } catch (_) {}
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _monthHeader(),
            const SizedBox(height: 8),
            const SizedBox(height: 8),
            _monthGrid(),
            const SizedBox(height: 16),
            Text('所选日期 学习记录', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            _dayDetail(),
          ],
        ),
      ),
    );
  }

  Widget _monthHeader() {
    final theme = Theme.of(context);
    final state = context.watch<CalendarState>();
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          onPressed: () => state.prevMonth(),
        ),
        Expanded(
          child: Center(
            child: Text('${state.year} 年 ${state.month} 月',
                style: theme.textTheme.titleMedium),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          onPressed: () => state.nextMonth(),
        ),
      ],
    );
  }

  Widget _monthGrid() {
    final state = context.watch<CalendarState>();
    final firstWeekdayBase = DateTime(state.year, state.month, 1);
    // 计算偏移：周一为一周起始
    final firstWeekday = firstWeekdayBase.weekday;
    final dayCount = DateTime(state.year, state.month + 1, 0).day;
    final cells = <Widget>[];
    cells.addAll(const [
      _Weekday('一'), _Weekday('二'), _Weekday('三'),
      _Weekday('四'), _Weekday('五'), _Weekday('六'), _Weekday('日'),
    ]);
    for (var i = 0; i < firstWeekday - 1; i++) {
      cells.add(const SizedBox.shrink());
    }
    final today = _todayStr();
    for (var d = 1; d <= dayCount; d++) {
      final dateStr = '${state.year.toString().padLeft(4, '0')}-${state.month.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
      final info = state.days.where((x) => x.date == dateStr).firstOrNull;
      final isToday = dateStr == today;
      cells.add(_dayCell(state, day: d, date: dateStr, info: info, isToday: isToday));
    }
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 7,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        mainAxisExtent: 44,
      ),
      itemCount: cells.length,
      itemBuilder: (context, i) => cells[i],
    );
  }

  String _todayStr() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Widget _dayCell(CalendarState state, {
    required int day,
    required String date,
    required DayInfo? info,
    required bool isToday,
  }) {
    final theme = Theme.of(context);
    final selected = state.selectedDate == date;
    final study = info != null && (info.reviewedWords > 0 || info.newWords > 0);
    final done = info?.allDone ?? false;

    Color bg = theme.colorScheme.surface;
    if (selected) {
      bg = theme.colorScheme.primaryContainer;
    } else if (done) {
      bg = Colors.green.shade100;
    } else if (isToday) {
      bg = theme.colorScheme.surfaceContainerHighest;
    }

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => state.selectDate(date),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.all(2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$day',
                style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: isToday ? FontWeight.bold : null)),
            const SizedBox(height: 1),
            Text(
              (info != null && info.newWords > 0) ? '${info.newWords}' : (study ? '·' : ''),
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                height: 1,
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dayDetail() {
    final theme = Theme.of(context);
    final state = context.watch<CalendarState>();
    if (state.selectedDate == null) {
      return const Text('请选择一个日期');
    }
    final info = state.days.where((x) => x.date == state.selectedDate).firstOrNull;
    final learned = state.selectedLearnedWords;
    final reviewed = state.selectedReviewedWords;
    if (info == null && learned.isEmpty && reviewed.isEmpty) {
      return const Card(
          child: Padding(
              padding: EdgeInsets.all(16), child: Text('该日没有学习记录')));
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(state.selectedDate!,
                style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Row(
              children: [
                _statItem('新学', learned.length),
                _statItem('复习', reviewed.length),
                _statItem('组数', info?.learnedGroups ?? 0),
              ],
            ),
            const SizedBox(height: 12),
            Text('当天学的单词 ${learned.length} 个',
                style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            if (learned.isEmpty)
              Text('当天没有新学单词',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.outline))
            else
              for (final item in learned) _wordLine(theme, item),
            if (reviewed.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('当天复习的单词 ${reviewed.length} 个',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final item in reviewed)
                _wordLine(theme, item, dim: true),
            ],
          ],
        ),
      ),
    );
  }
  Widget _wordLine(ThemeData theme, Map<String, dynamic> item, {bool dim = false}) {
    final word = item['word'] as String? ?? '';
    final phonetic = item['phonetic'] as String? ?? '';
    final defs = item['defs_text'] as String? ?? '';
    final nameColor = dim ? theme.colorScheme.onSurfaceVariant : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            phonetic.isNotEmpty ? '$word  $phonetic' : word,
            style: theme.textTheme.bodyMedium
                ?.copyWith(fontWeight: FontWeight.w600, color: nameColor),
          ),
          if (defs.isNotEmpty)
            Text(defs,
                style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }

  Widget _statItem(String label, int value) {
    return Expanded(
      child: Column(
        children: [
          Text('$value',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Weekday extends StatelessWidget {
  final String label;
  const _Weekday(this.label);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant)),
    );
  }
}