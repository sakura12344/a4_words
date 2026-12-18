import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/home_state.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<HomeState>().refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<HomeState>();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('首页')),
      body: RefreshIndicator(
        onRefresh: () => context.read<HomeState>().refresh(),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (state.error != null)
              Card(
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(state.error!),
                ),
              ),
            Text('今日概览', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            _statsGrid(state),
            const SizedBox(height: 8),
            if (state.allDoneToday)
              Card(
                color: theme.colorScheme.tertiaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(Icons.verified_outlined,
                          color: theme.colorScheme.onTertiaryContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('今日学习计划已全部完成',
                            style: TextStyle(
                                color: theme.colorScheme.onTertiaryContainer)),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _statsGrid(HomeState state) {
    final cards = <_StatCard>[
      _StatCard(label: '今日新学', value: state.todayNew, icon: Icons.add),
      _StatCard(label: '待复习', value: state.dueCount, icon: Icons.autorenew),
      _StatCard(label: '逾期未复习', value: state.overdueCount, icon: Icons.warning_amber),
      _StatCard(label: '已掌握', value: state.masteredCount, icon: Icons.emoji_events),
      _StatCard(label: '连续打卡', value: state.streak, icon: Icons.local_fire_department),
    ];
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        mainAxisExtent: 96,
      ),
      itemCount: cards.length,
      itemBuilder: (context, i) => cards[i],
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(height: 4),
            Text('$value',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}