import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

class QuadrantsPage extends ConsumerWidget {
  const QuadrantsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(tasksStreamProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '四象限',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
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
          data: (allItems) {
            final pending = allItems.where((t) => !t.isCompleted).toList();
            final byQuadrant = <TaskQuadrant, List<TaskItem>>{
              for (final q in TaskQuadrant.values)
                q: pending.where((t) => t.quadrant == q).toList(),
            };
            final unclassified = pending
                .where((t) => t.quadrant == null)
                .toList();

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  '长按下方任务可拖拽放入象限；新任务默认不分类，由您自主决定重要与紧急性。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _QuadrantDropZone(
                        quadrant: TaskQuadrant.q1,
                        icon: Icons.alarm_on_rounded,
                        tasks: byQuadrant[TaskQuadrant.q1] ?? const [],
                        onDropTask: (taskId) => ref
                            .read(taskActionsProvider)
                            .updateQuadrant(taskId, TaskQuadrant.q1),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _QuadrantDropZone(
                        quadrant: TaskQuadrant.q2,
                        icon: Icons.event_note_rounded,
                        tasks: byQuadrant[TaskQuadrant.q2] ?? const [],
                        onDropTask: (taskId) => ref
                            .read(taskActionsProvider)
                            .updateQuadrant(taskId, TaskQuadrant.q2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _QuadrantDropZone(
                        quadrant: TaskQuadrant.q3,
                        icon: Icons.bolt_rounded,
                        tasks: byQuadrant[TaskQuadrant.q3] ?? const [],
                        onDropTask: (taskId) => ref
                            .read(taskActionsProvider)
                            .updateQuadrant(taskId, TaskQuadrant.q3),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _QuadrantDropZone(
                        quadrant: TaskQuadrant.q4,
                        icon: Icons.spa_outlined,
                        tasks: byQuadrant[TaskQuadrant.q4] ?? const [],
                        onDropTask: (taskId) => ref
                            .read(taskActionsProvider)
                            .updateQuadrant(taskId, TaskQuadrant.q4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                DragTarget<String>(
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
                                '暂无未分类待办任务（拖拽任务到此处可取消分类）',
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
  const _QuadrantDropZone({
    required this.quadrant,
    required this.icon,
    required this.tasks,
    required this.onDropTask,
  });

  final TaskQuadrant quadrant;
  final IconData icon;
  final List<TaskItem> tasks;
  final ValueChanged<String> onDropTask;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = TaskLensColors.quadrantAccent(quadrant);
    final tint = TaskLensColors.quadrantTint(quadrant);

    return DragTarget<String>(
      onAcceptWithDetails: (details) => onDropTask(details.data),
      builder: (context, candidateData, _) {
        final isHovering = candidateData.isNotEmpty;
        return Container(
          constraints: const BoxConstraints(minHeight: 168),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: isHovering ? 0.95 : 0.65),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isHovering ? accent : accent.withValues(alpha: 0.25),
              width: isHovering ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      quadrant.label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '${tasks.length}',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    quadrant.actionHint,
                    style: TextStyle(
                      fontSize: 11,
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (tasks.isEmpty)
                Text(
                  '长按拖拽任务至此',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                )
              else
                ...tasks.map(
                  (task) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: LongPressDraggable<String>(
                      data: task.id,
                      feedback: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 170,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => context.push('/task/${task.id}'),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  task.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              PopupMenuButton<String>(
                                padding: EdgeInsets.zero,
                                iconSize: 16,
                                tooltip: '调整分类',
                                onSelected: (code) {
                                  ref
                                      .read(taskActionsProvider)
                                      .updateQuadrant(
                                        task.id,
                                        TaskQuadrant.fromCode(code),
                                      );
                                },
                                itemBuilder: (_) => [
                                  ...TaskQuadrant.values.map(
                                    (q) => PopupMenuItem(
                                      value: q.code,
                                      child: Text('${q.code} · ${q.label}'),
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: '',
                                    child: Text('移回未分类'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DraggableTaskMiniCard extends StatelessWidget {
  const _DraggableTaskMiniCard({
    required this.task,
    required this.onTap,
    required this.onPickQuadrant,
  });

  final TaskItem task;
  final VoidCallback onTap;
  final ValueChanged<TaskQuadrant?> onPickQuadrant;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LongPressDraggable<String>(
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
                        '截止: ${formatDateTimeShort(task.deadlineAtLocal)}',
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
