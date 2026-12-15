import 'package:tasklens/features/tasks/task_menu.dart';
import 'package:tasklens/features/habits/hub.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

class HomeDashboardPage extends ConsumerWidget {
  const HomeDashboardPage({super.key});

  static const List<String> _weekdays = [
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(tasksStreamProvider);
    final permAsync = ref.watch(permissionStateProvider);
    final nowLocal = ref.watch(liveNowProvider).value ?? DateTime.now();
    final nowUtc = nowLocal.toUtc();
    final weekday = _weekdays[(nowLocal.weekday - 1).clamp(0, 6)];

    final permNeedsAttention = permAsync.maybeWhen(
      data: (perm) => !perm.canShowNotifications || !perm.exactAlarmAllowed,
      orElse: () => false,
    );

    return Scaffold(
      body: SafeArea(
        child: tasksAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('任务读取失败: ${err.runtimeType}'),
            ),
          ),
          data: (items) {
            final stats = AppDatabase.computeStats(items, nowUtc: nowUtc);
            final overdueList = items
                .where((t) => t.statusAt(nowUtc) == TaskDerivedStatus.overdue)
                .toList(growable: false);
            final dueSoonList = items
                .where((t) => t.isDueSoonAt(nowUtc))
                .toList(growable: false);
            final todayList = items
                .where(
                  (t) =>
                      t.isTodayAt(nowLocal) &&
                      t.statusAt(nowUtc) != TaskDerivedStatus.overdue,
                )
                .toList(growable: false);

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _buildHeader(
                  context,
                  nowLocal: nowLocal,
                  weekday: weekday,
                  permNeedsAttention: permNeedsAttention,
                ),
                const SizedBox(height: 16),
                _buildStatsRow(context, stats),
                const SizedBox(height: 16),
                _buildQuickActions(context),
                const TodayHabits(),
                const SizedBox(height: 20),
                if (items.isEmpty) _buildEmptyState(context),
                if (overdueList.isNotEmpty) ...[
                  _buildSectionHeader(
                    context,
                    title: '已逾期 (${overdueList.length})',
                    onSeeAll: () => context.go('/tasks'),
                    accent: const Color(0xFFDC2626),
                  ),
                  const SizedBox(height: 8),
                  ...overdueList
                      .take(3)
                      .map(
                        (task) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: TaskCard(
                            onLongPress: () =>
                                taskMenu(context, ref, task.id, task.title),
                            task: task,
                            nowLocal: nowLocal,
                            onTap: () => context.push('/task/${task.id}'),
                            onToggleCompleted: (val) => ref
                                .read(taskActionsProvider)
                                .setCompleted(
                                  task.id,
                                  context: context,
                                  completed: val,
                                ),
                          ),
                        ),
                      ),
                  const SizedBox(height: 12),
                ],
                if (dueSoonList.isNotEmpty) ...[
                  _buildSectionHeader(
                    context,
                    title: '即将截止 (${dueSoonList.length})',
                    onSeeAll: () => context.go('/tasks'),
                  ),
                  const SizedBox(height: 8),
                  ...dueSoonList
                      .take(4)
                      .map(
                        (task) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: TaskCard(
                            onLongPress: () =>
                                taskMenu(context, ref, task.id, task.title),
                            task: task,
                            nowLocal: nowLocal,
                            onTap: () => context.push('/task/${task.id}'),
                            onToggleCompleted: (val) => ref
                                .read(taskActionsProvider)
                                .setCompleted(
                                  task.id,
                                  context: context,
                                  completed: val,
                                ),
                          ),
                        ),
                      ),
                  const SizedBox(height: 12),
                ],
                if (todayList.isNotEmpty) ...[
                  _buildSectionHeader(
                    context,
                    title: '今日任务 (${todayList.length})',
                    onSeeAll: () => context.go('/tasks'),
                  ),
                  const SizedBox(height: 8),
                  ...todayList
                      .take(4)
                      .map(
                        (task) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: TaskCard(
                            onLongPress: () =>
                                taskMenu(context, ref, task.id, task.title),
                            task: task,
                            nowLocal: nowLocal,
                            onTap: () => context.push('/task/${task.id}'),
                            onToggleCompleted: (val) => ref
                                .read(taskActionsProvider)
                                .setCompleted(
                                  task.id,
                                  context: context,
                                  completed: val,
                                ),
                          ),
                        ),
                      ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required DateTime nowLocal,
    required String weekday,
    required bool permNeedsAttention,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [
                    TaskLensColors.brandPurple,
                    TaskLensColors.brandPurpleDeep,
                  ],
                ),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(
                Icons.center_focus_strong_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'TaskLens',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: TaskLensColors.brandPurpleDeep,
                    ),
                  ),
                  Text(
                    '智能任务识别与截止管理',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '提醒与通知设置',
              onPressed: () => context.push('/settings/reminders'),
              icon: Badge(
                isLabelVisible: permNeedsAttention,
                child: const Icon(Icons.notifications_none_rounded),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              '${nowLocal.month}月${nowLocal.day}日',
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(width: 8),
            Text(
              weekday,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w500,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStatsRow(BuildContext context, TaskStatsSummary stats) {
    return Row(
      children: [
        Expanded(
          child: _StatTile(
            count: stats.pendingCount,
            label: '待处理',
            bgColor: TaskLensColors.brandPurpleSoft,
            textColor: TaskLensColors.brandPurpleDeep,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StatTile(
            count: stats.dueSoonCount,
            label: '即将截止',
            bgColor: const Color(0xFFFEF3C7),
            textColor: const Color(0xFFB45309),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _StatTile(
            count: stats.overdueCount,
            label: '已逾期',
            bgColor: const Color(0xFFFEE2E2),
            textColor: const Color(0xFFB91C1C),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickActions(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => context.push('/scan'),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    TaskLensColors.brandPurple,
                    TaskLensColors.brandPurpleDeep,
                  ],
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.camera_alt_outlined,
                    color: Colors.white,
                    size: 28,
                  ),
                  SizedBox(height: 8),
                  Text(
                    '上传任务截图',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'AI 识别与批量导入',
                    style: TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => context.push('/task/new'),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: TaskLensColors.cardBorderLight),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.add_circle_outline_rounded,
                    color: TaskLensColors.brandPurple,
                    size: 28,
                  ),
                  SizedBox(height: 8),
                  Text(
                    '手动创建任务',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: TaskLensColors.brandPurpleDeep,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    '手动填写任务信息',
                    style: TextStyle(fontSize: 11, color: Colors.black54),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required String title,
    required VoidCallback onSeeAll,
    Color? accent,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: accent ?? Theme.of(context).colorScheme.onSurface,
          ),
        ),
        TextButton(onPressed: onSeeAll, child: const Text('查看全部 >')),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            const Icon(
              Icons.task_alt_rounded,
              size: 44,
              color: TaskLensColors.brandPurple,
            ),
            const SizedBox(height: 12),
            const Text(
              '当前暂无待办任务',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '可点击上方「上传任务截图」提取课程/群通知任务，或「手动创建任务」。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.count,
    required this.label,
    required this.bgColor,
    required this.textColor,
  });

  final int count;
  final String label;
  final Color bgColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: textColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}
