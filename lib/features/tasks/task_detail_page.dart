import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/services/reminder_planner.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_editor_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

class TaskDetailPage extends ConsumerWidget {
  const TaskDetailPage({required this.taskId, super.key});

  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(tasksStreamProvider);
    final nowLocal = ref.watch(liveNowProvider).value ?? DateTime.now();
    final storage = ref.read(privateAssetStorageProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('任务详情')),
      body: SafeArea(
        child: tasksAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(child: Text('加载失败: ${err.runtimeType}')),
          data: (items) {
            final task = items.where((t) => t.id == taskId).firstOrNull;
            if (task == null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('任务不存在或已被删除'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => context.go('/'),
                      child: const Text('返回首页'),
                    ),
                  ],
                ),
              );
            }

            final status = task.statusAt(nowLocal.toUtc());
            final quadrant = task.quadrant;

            return Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              task.title,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Chip(label: Text(status.label)),
                        ],
                      ),
                      if (task.courseName != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          task.courseName!,
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            children: [
                              _DetailRow(
                                icon: Icons.play_circle_outline_rounded,
                                label: '开始时间',
                                value: formatDateTimeFull(task.startAtLocal),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.flag_outlined,
                                label: '截止时间',
                                value: formatDateTimeFull(
                                  task.deadlineAtLocal,
                                  showSeconds: true,
                                ),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.hourglass_bottom_rounded,
                                label: '剩余时间',
                                value: formatRemainingLabel(
                                  task.deadlineAtLocal,
                                  completed: task.isCompleted,
                                  nowLocal: nowLocal,
                                ),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.grid_view_rounded,
                                label: '任务分类',
                                value: quadrant?.label ?? '暂未分类',
                                valueColor: TaskLensColors.quadrantAccent(
                                  quadrant,
                                ),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.notifications_active_outlined,
                                label: '提醒设置',
                                value: task.reminders.isEmpty
                                    ? '无未来提醒节点'
                                    : task.reminders
                                          .map(
                                            (r) =>
                                                ReminderPlanner
                                                    .formatOffsetSecondsLabel(
                                                  task.reminderOffsetSecondsFor(
                                                    r,
                                                  ),
                                                ),
                                          )
                                          .join(' · '),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (task.description != null &&
                          task.description!.isNotEmpty) ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '任务描述',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(task.description!),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      if (task.sources.isNotEmpty) ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '原始截图',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FutureBuilder<File>(
                                  future: storage.resolvePrivateFile(
                                    task.sources.first.asset.privatePath,
                                  ),
                                  builder: (context, snap) {
                                    final file = snap.data;
                                    if (file == null || !file.existsSync()) {
                                      return const Text('原图文件不存在');
                                    }
                                    return InkWell(
                                      onTap: () => showDialog<void>(
                                        context: context,
                                        builder: (_) => Dialog(
                                          child: InteractiveViewer(
                                            child: Image.file(file),
                                          ),
                                        ),
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.file(
                                          file,
                                          height: 220,
                                          width: double.infinity,
                                          fit: BoxFit.contain,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      top: BorderSide(color: TaskLensColors.cardBorderLight),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: TaskLensColors.brandPurple,
                          ),
                          onPressed: () => ref
                              .read(taskActionsProvider)
                              .setCompleted(
                                task.id,
                                completed: !task.isCompleted,
                              ),
                          icon: Icon(
                            task.isCompleted
                                ? Icons.replay_rounded
                                : Icons.check_rounded,
                          ),
                          label: Text(task.isCompleted ? '恢复待办' : '标记完成'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => context.push(
                          '/task/${task.id}/edit',
                          extra: TaskEditorArgs(existingTask: task),
                        ),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('编辑'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                        ),
                        onPressed: () async {
                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('确认删除任务？'),
                              content: const Text(
                                '删除后将同时取消关联的系统提醒，并清理不再被其他任务引用的私有截图。',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(false),
                                  child: const Text('取消'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFDC2626),
                                  ),
                                  onPressed: () => Navigator.of(ctx).pop(true),
                                  child: const Text('确认删除'),
                                ),
                              ],
                            ),
                          );
                          if (confirm == true && context.mounted) {
                            await ref
                                .read(taskActionsProvider)
                                .deleteTask(task.id);
                            if (context.mounted) context.pop();
                          }
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('删除'),
                      ),
                    ],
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

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: TaskLensColors.brandPurple),
        const SizedBox(width: 10),
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: Colors.black54),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}
