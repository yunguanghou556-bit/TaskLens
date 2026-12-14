import 'package:tasklens/features/tasks/task_menu.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/habits/report.dart';
import 'package:go_router/go_router.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});
  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage>
    with SingleTickerProviderStateMixin {
  late final TabController tabs;
  int last = 0;
  @override
  void initState() {
    super.initState();
    tabs = TabController(length: 2, vsync: this);
    tabs.addListener(changed);
    ref.read(storeProvider).load().then((book) {
      if (mounted && last == 0 && book.data['statsTab'] == 1) {
        last = 1;
        tabs.index = 1;
      }
    });
  }

  void changed() {
    if (tabs.indexIsChanging || last == tabs.index) return;
    final index = last = tabs.index;
    ref.read(storeProvider).change((b) => b.data['statsTab'] = index);
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      children: [
        TabBar(
          controller: tabs,
          tabs: const [
            Tab(text: '任务统计'),
            Tab(text: '打卡统计'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: tabs,
            children: const [_TaskStats(), HabitReport()],
          ),
        ),
      ],
    ),
  );
}

enum StatsRange { week, month, year, all }

class _TaskStats extends ConsumerStatefulWidget {
  const _TaskStats();

  @override
  ConsumerState<_TaskStats> createState() => _TaskStatsState();
}

class _TaskStatsState extends ConsumerState<_TaskStats> {
  StatsRange _range = StatsRange.week;

  Future<void> _confirmResetStats(int? currentResetAtMs) async {
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重置统计'),
        content: const Text('将记录当前时间为统计起点，仅统计重置后新创建的任务；您已有的待办与历史任务不会被删除。'),
        actions: [
          if (currentResetAtMs != null)
            TextButton(
              onPressed: () => Navigator.of(context).pop('restore'),
              child: const Text('恢复全部历史'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('reset'),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'reset') {
      await ref.read(taskActionsProvider).resetStatsBaseline();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已重置统计起点，仅统计之后新建的任务')));
    } else if (action == 'restore') {
      await ref.read(taskActionsProvider).clearStatsResetBaseline();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已恢复统计全部历史任务')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(tasksStreamProvider);
    final resetAtMs = ref.watch(statsResetAtUtcMsProvider).value;
    final nowLocal = ref.watch(liveNowProvider).value ?? DateTime.now();
    final nowUtc = nowLocal.toUtc();

    return Scaffold(
      appBar: AppBar(
        title: const Text('统计', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          TextButton.icon(
            onPressed: () => _confirmResetStats(resetAtMs),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('重置'),
          ),
        ],
      ),
      body: SafeArea(
        child: tasksAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(child: Text('加载失败: ${err.runtimeType}')),
          data: (allItems) {
            final filtered = allItems.where((item) {
              if (resetAtMs != null && item.row.createdAtUtcMs < resetAtMs) {
                return false;
              }
              if (_range == StatsRange.all) return true;
              final cutoffMs = switch (_range) {
                StatsRange.week => DateTime(
                  nowLocal.year,
                  nowLocal.month,
                  nowLocal.day - nowLocal.weekday + 1,
                ),
                StatsRange.month => DateTime(nowLocal.year, nowLocal.month),
                _ => DateTime(nowLocal.year),
              }.millisecondsSinceEpoch;
              return [
                item.row.createdAtUtcMs,
                item.row.deadlineAtUtcMs,
                ?item.row.completedAtUtcMs,
              ].any(
                (ms) => ms >= cutoffMs && ms <= nowUtc.millisecondsSinceEpoch,
              );
            }).toList();

            final stats = AppDatabase.computeStats(
              filtered,
              nowUtc: nowUtc,
              trendDays: _range == StatsRange.month ? 14 : 7,
            );

            void details(int mode) {
              final rows = filtered
                  .where(
                    (t) =>
                        mode == 0 ||
                        (mode == 1
                            ? t.isCompleted
                            : t.row.deadlineAtUtcMs <=
                                  nowUtc.millisecondsSinceEpoch),
                  )
                  .toList();
              showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (rows.isEmpty) const ListTile(title: Text('暂无任务')),
                      for (final task in rows)
                        ListTile(
                          title: Text(task.title),
                          onLongPress: () {
                            Navigator.pop(ctx);
                            taskMenu(context, ref, task.id, task.title);
                          },
                          subtitle: Text(
                            task.deadlineAtLocal.toString().substring(0, 16),
                          ),
                          trailing: Icon(
                            task.isCompleted
                                ? Icons.check_circle
                                : Icons.circle_outlined,
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            context.push('/task/${task.id}');
                          },
                        ),
                    ],
                  ),
                ),
              );
            }

            final rateText = stats.onTimeRatePercent == null
                ? '--'
                : '${stats.onTimeRatePercent!.toStringAsFixed(1)}%';

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                SegmentedButton<StatsRange>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: StatsRange.week, label: Text('本周')),
                    ButtonSegment(value: StatsRange.month, label: Text('本月')),
                    ButtonSegment(value: StatsRange.year, label: Text("本年")),
                    ButtonSegment(value: StatsRange.all, label: Text('全部')),
                  ],
                  selected: {_range},
                  onSelectionChanged: (set) {
                    setState(() => _range = set.first);
                  },
                ),
                if (resetAtMs != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: TaskLensColors.brandPurpleSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.filter_alt_outlined,
                          size: 16,
                          color: TaskLensColors.brandPurpleDeep,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '统计起点：${formatDateTimeFull(DateTime.fromMillisecondsSinceEpoch(resetAtMs, isUtc: true).toLocal())} 之后新建的任务',
                            style: const TextStyle(
                              fontSize: 11,
                              color: TaskLensColors.brandPurpleDeep,
                            ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => ref
                              .read(taskActionsProvider)
                              .clearStatsResetBaseline(),
                          child: const Text(
                            '恢复全部',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => details(0),
                        child: _MetricCard(
                          value: '${stats.totalCount}',
                          label: '任务总数',
                          bgColor: TaskLensColors.brandPurpleSoft,
                          fgColor: TaskLensColors.brandPurpleDeep,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () => details(1),
                        child: _MetricCard(
                          value: '${stats.completedCount}',
                          label: '已完成',
                          bgColor: const Color(0xFFD1FAE5),
                          fgColor: const Color(0xFF065F46),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () => details(2),
                        child: _MetricCard(
                          value: rateText,
                          label: '准时完成率',
                          bgColor: const Color(0xFFF3F4F6),
                          fgColor: const Color(0xFF1F2937),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '完成率 ${stats.totalCount == 0 ? '—' : '${(100 * stats.completedCount / stats.totalCount).round()}%'} · 准时完成率口径：已到截止期任务中在截止前完成占比（当前已到期 ${stats.duePassedTotalCount} 项，按时完成 ${stats.onTimeCompletedDuePassedCount} 项）',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '任务趋势',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 140,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _TrendLinePainter(
                              counts: stats.dailyCreatedCounts,
                              lineColor: TaskLensColors.brandPurple,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '四象限分布',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            SizedBox(
                              width: 116,
                              height: 116,
                              child: CustomPaint(
                                painter: _DonutChartPainter(
                                  counts: stats.quadrantCounts,
                                  unclassifiedCount: stats.unclassifiedCount,
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${stats.totalCount}',
                                        style: const TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const Text(
                                        '总任务数',
                                        style: TextStyle(fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                children: [
                                  ...TaskQuadrant.values.map(
                                    (q) => _LegendRow(
                                      color: TaskLensColors.quadrantAccent(q),
                                      label: q.label,
                                      count: stats.quadrantCounts[q] ?? 0,
                                      total: stats.totalCount,
                                    ),
                                  ),
                                  _LegendRow(
                                    color: TaskLensColors.quadrantAccent(null),
                                    label: '未分类',
                                    count: stats.unclassifiedCount,
                                    total: stats.totalCount,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.value,
    required this.label,
    required this.bgColor,
    required this.fgColor,
  });

  final String value;
  final String label;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: fgColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fgColor.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.color,
    required this.label,
    required this.count,
    required this.total,
  });

  final Color color;
  final String label;
  final int count;
  final int total;

  @override
  Widget build(BuildContext context) {
    final pct = total == 0 ? 0.0 : (count / total) * 100;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
          Text(
            '$count (${pct.toStringAsFixed(0)}%)',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _TrendLinePainter extends CustomPainter {
  const _TrendLinePainter({required this.counts, required this.lineColor});

  final List<int> counts;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFFEAE6F5)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * (i / 3);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (counts.isEmpty) return;
    final maxVal = math.max(1, counts.reduce(math.max));
    final stepX = counts.length == 1
        ? size.width
        : size.width / (counts.length - 1);

    final path = Path();
    final points = <Offset>[];
    for (var i = 0; i < counts.length; i++) {
      final x = counts.length == 1 ? size.width / 2 : i * stepX;
      final normalized = counts[i] / maxVal;
      final y = size.height - 12 - normalized * (size.height - 24);
      final pt = Offset(x, y);
      points.add(pt);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }

    final strokePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    final dotFill = Paint()..color = lineColor;
    for (final pt in points) {
      canvas.drawCircle(pt, 4, dotFill);
      canvas.drawCircle(pt, 2, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendLinePainter oldDelegate) =>
      oldDelegate.counts != counts || oldDelegate.lineColor != lineColor;
}

class _DonutChartPainter extends CustomPainter {
  const _DonutChartPainter({
    required this.counts,
    required this.unclassifiedCount,
  });

  final Map<TaskQuadrant, int> counts;
  final int unclassifiedCount;

  @override
  void paint(Canvas canvas, Size size) {
    final total =
        counts.values.fold<int>(0, (a, b) => a + b) + unclassifiedCount;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: (math.min(size.width, size.height) / 2) - 10,
    );
    const strokeWidth = 14.0;

    if (total == 0) {
      canvas.drawArc(
        rect,
        0,
        math.pi * 2,
        false,
        Paint()
          ..color = const Color(0xFFE5E7EB)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
      return;
    }

    var startAngle = -math.pi / 2;
    void drawSlice(int count, Color color) {
      if (count <= 0) return;
      final sweep = (count / total) * math.pi * 2;
      canvas.drawArc(
        rect,
        startAngle,
        sweep,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth,
      );
      startAngle += sweep;
    }

    for (final q in TaskQuadrant.values) {
      drawSlice(counts[q] ?? 0, TaskLensColors.quadrantAccent(q));
    }
    drawSlice(unclassifiedCount, TaskLensColors.quadrantAccent(null));
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) =>
      oldDelegate.counts != counts ||
      oldDelegate.unclassifiedCount != unclassifiedCount;
}
