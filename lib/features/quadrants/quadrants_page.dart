import 'package:tasklens/features/tasks/task_menu.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

final quadrantCountsProvider = StreamProvider.autoDispose<List<int>>(
  (ref) => ref.watch(appDatabaseProvider).watchQuadrantCounts(),
);
final unclassifiedProvider = StreamProvider.autoDispose<List<TaskRow>>(
  (ref) => ref.watch(appDatabaseProvider).watchUnclassified(),
);

class QuadrantsPage extends ConsumerWidget {
  const QuadrantsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(unclassifiedProvider);
    final counts = ref.watch(quadrantCountsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('四象限', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            tooltip: '手动新建任务',
            onPressed: () => context.push('/task/new'),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: tasksAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(child: Text('加载失败: ${err.runtimeType}')),
          data: (unclassified) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  '长按任务后拖入象限，原地松手可编辑或删除。',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                counts.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, _) => const Text('暂时无法读取象限数量'),
                  data: (totals) => Column(
                    children: [
                      for (var row = 0; row < 2; row++) ...[
                        if (row > 0) const SizedBox(height: 10),
                        Row(
                          children: [
                            for (final q
                                in TaskQuadrant.values
                                    .skip(row * 2)
                                    .take(2)) ...[
                              if (q.index.isOdd) const SizedBox(width: 10),
                              Expanded(
                                child: _QuadrantDropZone(
                                  quadrant: q,
                                  count: totals[q.index],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                DragTarget<String>(
                  onWillAcceptWithDetails: (details) =>
                      !unclassified.any((row) => row.id == details.data),
                  onAcceptWithDetails: (details) => ref
                      .read(taskActionsProvider)
                      .updateQuadrant(details.data, null),
                  builder: (context, candidateData, _) {
                    final active = candidateData.isNotEmpty;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: active
                            ? TaskLensColors.brandPurpleSoft
                            : Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: active
                              ? TaskLensColors.brandPurple
                              : TaskLensColors.cardBorderLight,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '未分类任务 (${unclassified.length})',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (unclassified.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                '暂无未分类任务，可在象限内调整分类',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          else
                            ...unclassified.map(
                              (task) => _DraggableTaskMiniCard(
                                onHold: () =>
                                    taskMenu(context, ref, task.id, task.title),
                                task: task,
                                onTap: () => context.push('/task/${task.id}'),
                                onPickQuadrant: (q) => ref
                                    .read(taskActionsProvider)
                                    .updateQuadrant(task.id, q),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QuadrantDropZone extends ConsumerWidget {
  const _QuadrantDropZone({required this.quadrant, required this.count});
  final TaskQuadrant quadrant;
  final int count;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = TaskLensColors.quadrantAccent(quadrant);
    final tint = TaskLensColors.quadrantTint(quadrant);
    const icons = [
      Icons.alarm_on_rounded,
      Icons.event_note_rounded,
      Icons.bolt_rounded,
      Icons.spa_outlined,
    ];
    return DragTarget<String>(
      onAcceptWithDetails: (d) =>
          ref.read(taskActionsProvider).updateQuadrant(d.data, quadrant),
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty;
        final radius = BorderRadius.circular(20);
        return Material(
          key: ValueKey('zone-${quadrant.code}'),
          color: tint.withValues(alpha: active ? 1 : 0.72),
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: accent.withValues(alpha: active ? 1 : 0.25),
              width: active ? 2 : 1,
            ),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: () => Navigator.of(context, rootNavigator: true).push<void>(
              MaterialPageRoute(
                builder: (_) => QuadrantTasksPage(quadrant: quadrant),
              ),
            ),
            child: SizedBox(
              height: 134,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(icons[quadrant.index], color: accent, size: 22),
                        const Spacer(),
                        Icon(
                          active
                              ? Icons.add_circle_outline
                              : Icons.chevron_right_rounded,
                          color: accent,
                          size: 20,
                        ),
                      ],
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          quadrant.label,
                          style: TextStyle(
                            color: accent,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '$count',
                              style: const TextStyle(
                                fontSize: 30,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '项待完成',
                              style: TextStyle(
                                fontSize: 12,
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class QuadrantTasksPage extends ConsumerWidget {
  const QuadrantTasksPage({required this.quadrant, super.key});
  final TaskQuadrant quadrant;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(tasksStreamProvider);
    final now = ref.watch(liveNowProvider).value;
    return Scaffold(
      appBar: AppBar(
        title: Text(quadrant.label),
        backgroundColor: TaskLensColors.quadrantTint(quadrant),
      ),
      body: SafeArea(
        child: tasks.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => const Center(child: Text('任务加载失败')),
          data: (all) {
            final items = all
                .where((t) => !t.isCompleted && t.quadrant == quadrant)
                .toList();
            if (items.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      color: TaskLensColors.quadrantAccent(quadrant),
                      size: 44,
                    ),
                    const SizedBox(height: 12),
                    const Text('这个象限暂无待办任务'),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('返回四象限'),
                    ),
                  ],
                ),
              );
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                  child: Row(
                    children: [
                      Expanded(child: Text('${items.length} 项待完成 · 按截止时间排序')),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final task = items[i];
                      return Row(
                        key: ValueKey(task.id),
                        children: [
                          Expanded(
                            child: TaskCard(
                              onLongPress: () =>
                                  taskMenu(context, ref, task.id, task.title),
                              task: task,
                              nowLocal: now,
                              onTap: () => context.push('/task/${task.id}'),
                              onToggleCompleted: (v) => ref
                                  .read(taskActionsProvider)
                                  .setCompleted(
                                    task.id,
                                    context: context,
                                    completed: v,
                                  ),
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '调整分类',
                            onSelected: (code) => ref
                                .read(taskActionsProvider)
                                .updateQuadrant(
                                  task.id,
                                  TaskQuadrant.fromCode(code),
                                ),
                            itemBuilder: (_) => [
                              for (final q in TaskQuadrant.values)
                                if (q != quadrant)
                                  PopupMenuItem(
                                    value: q.code,
                                    child: Text(q.label),
                                  ),
                              const PopupMenuItem(
                                value: '',
                                child: Text('移回未分类'),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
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

class _DraggableTaskMiniCard extends StatefulWidget {
  final VoidCallback onHold;
  const _DraggableTaskMiniCard({
    required this.onHold,
    required this.task,
    required this.onTap,
    required this.onPickQuadrant,
  });

  final TaskRow task;
  final VoidCallback onTap;
  final ValueChanged<TaskQuadrant?> onPickQuadrant;
  @override
  State<_DraggableTaskMiniCard> createState() => _MiniState();
}

class _MiniState extends State<_DraggableTaskMiniCard> {
  TaskRow get task => widget.task;
  VoidCallback get onTap => widget.onTap;
  ValueChanged<TaskQuadrant?> get onPickQuadrant => widget.onPickQuadrant;
  double distance = 0;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LongPressDraggable<String>(
        maxSimultaneousDrags: 1,
        onDragStarted: () => distance = 0,
        onDragUpdate: (details) => distance += details.delta.distance,
        onDragEnd: (details) {
          if (distance < 12) {
            widget.onHold();
          }
        },
        data: task.id,
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 220,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              task.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: TaskLensColors.pageBackgroundLight,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.drag_indicator_rounded, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  onTap: onTap,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '截止: ${formatDateTimeShort(DateTime.fromMillisecondsSinceEpoch(task.deadlineAtUtcMs))}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<TaskQuadrant>(
                onSelected: onPickQuadrant,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    '去分类 >',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: TaskLensColors.brandPurple,
                    ),
                  ),
                ),
                itemBuilder: (context) => TaskQuadrant.values
                    .map(
                      (q) => PopupMenuItem(
                        value: q,
                        child: Text('${q.code} · ${q.label}'),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
