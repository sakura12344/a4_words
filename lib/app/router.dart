import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../state/calendar_state.dart';
import '../state/home_state.dart';
import '../pages/home_page.dart';
import '../pages/study_page.dart';
import '../pages/review_page.dart';
import '../pages/calendar_page.dart';
import '../pages/settings_page.dart';
import '../pages/study_session_page.dart';
import '../pages/daily_review_page.dart';
import '../pages/review_session_page.dart';

/// 应用路由：底部 5 Tab（StatefulShellRoute 保持各 Tab 状态）+ 子页面。
abstract final class AppRoutes {
  static const home = '/';
  static const study = '/study';
  static const studySession = '/study/session';
  static const dailyReview = '/study/daily-review';
  static const review = '/review';
  static const reviewSession = '/review/session';
  static const calendar = '/calendar';
  static const settings = '/settings';
}

String _todayLabel() {
  final now = DateTime.now();
  final y = now.year.toString().padLeft(4, '0');
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

void refreshAllState(BuildContext context) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    context.read<HomeState>().refresh();
    final cal = context.read<CalendarState>();
    final selected = cal.selectedDate;
    cal.loadMonth().then((_) {
      if (context.mounted) cal.selectDate(selected ?? _todayLabel());
    }).catchError((_) {});
  });
}

void _refreshTab(BuildContext context, int i) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    switch (i) {
      case 0:
        context.read<HomeState>().refresh();
      case 1:
          case 3:
        final cal = context.read<CalendarState>();
        cal.loadMonth().then((_) {
          if (context.mounted) cal.selectDate(_todayLabel());
        }).catchError((_) {});
    }
  });
}
class _HomeShell extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const _HomeShell(this.navigationShell);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (i) {
          navigationShell.goBranch(
            i,
            initialLocation: i == navigationShell.currentIndex,
          );
          _refreshTab(context, i);
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '首页'),
          NavigationDestination(icon: Icon(Icons.school_outlined), selectedIcon: Icon(Icons.school), label: '学习'),
          NavigationDestination(icon: Icon(Icons.autorenew), selectedIcon: Icon(Icons.published_with_changes), label: '复习'),
          NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: '日历'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我的'),
        ],
      ),
    );
  }
}

/// 构建 GoRouter
GoRouter buildRouter() {
  return GoRouter(
    initialLocation: AppRoutes.home,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) => _HomeShell(navigationShell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.home, builder: (context, state) => const HomePage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.study, builder: (context, state) => const StudyPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.review, builder: (context, state) => const ReviewPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.calendar, builder: (context, state) => const CalendarPage()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.settings, builder: (context, state) => const SettingsPage()),
          ]),
        ],
      ),
      GoRoute(
        path: AppRoutes.studySession,
        builder: (context, state) => StudySessionPage(
          sessionId: (state.extra as Map<String, dynamic>?)?['sessionId'] as int? ?? 0,
        ),
      ),
      GoRoute(path: AppRoutes.dailyReview, builder: (context, state) => const DailyReviewPage()),
      GoRoute(
        path: AppRoutes.reviewSession,
        builder: (context, state) => ReviewSessionPage(
          words: (state.extra as Map<String, dynamic>?)?['words'] as List<Map<String, dynamic>>? ?? const [],
        ),
      ),
    ],
  );
}