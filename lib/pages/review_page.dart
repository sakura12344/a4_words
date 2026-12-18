import 'package:flutter/material.dart' hide DateUtils;
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../app/router.dart';
import '../services/review_service.dart';
import '../utils/date_utils.dart';

class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key});

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  bool _loading = true;
  List<Map<String, dynamic>> _due = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final svc = Provider.of<ReviewService>(context, listen: false);
      final due = await svc.dueReviewWords(DateUtils.today());
      setState(() => _due = due);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('复习')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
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
                  Card(
                    color: theme.colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(Icons.autorenew, color: theme.colorScheme.primary, size: 32),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('今日待复习 ${_due.length} 个',
                                    style: theme.textTheme.titleMedium),
                                const SizedBox(height: 2),
                                Text('未到期卡片不可提前复习',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        color: theme.colorScheme.onPrimaryContainer)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_due.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Column(
                            children: [
                              const Icon(Icons.check_circle_outline, size: 48, color: Colors.green),
                              const SizedBox(height: 8),
                              Text('今日没有到期单词',
                                  style: theme.textTheme.titleMedium),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    Card(
                      child: ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.quiz_outlined)),
                        title: const Text('开始正式复习'),
                        subtitle: Text('共 ${_due.length} 词 · 认识 / 不认识'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          await context.push(AppRoutes.reviewSession,
                              extra: {'words': _due});
                          if (context.mounted) {
                            refreshAllState(context);
                            setState(() {});
                          }
                        },
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text('复习规则（分割复习第 1/2/4/7/15/30 天）',
                      style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text('认识：进入下一间隔；不认识：次日再复习；连续 6 次认识毕业。',
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
    );
  }
}
