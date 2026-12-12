import 'dart:io';
import 'package:tasklens/services/reminders/android_delivery.dart';
import 'package:tasklens/domain/entities/task_models.dart';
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

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    TaskItem task,
    String field,
  ) async {
    final actions = ref.read(taskActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    var start = task.startAtLocal;
    var end = task.deadlineAtLocal;
    var title = task.title;
    var description = task.description;
    final offsets = task.reminders.map(task.reminderOffsetSecondsFor).toSet();
    try {
      if (field == '任务分类') {
        final choice = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (sheet) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final q in [null, ...TaskQuadrant.values])
                  ListTile(
                    leading: Icon(
                      Icons.grid_view_rounded,
                      color: TaskLensColors.quadrantAccent(q),
                    ),
                    title: Text(q?.label ?? '暂未分类'),
                    trailing: q == task.quadrant
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.pop(sheet, q?.code ?? ''),
                  ),
              ],
            ),
          ),
        );
        if (choice != null) {
          await actions.updateQuadrant(task.id, TaskQuadrant.fromCode(choice));
        }
        return;
      }
      if (field == '提醒设置') {
        if (task.isCompleted || !end.isAfter(DateTime.now())) {
          messenger.showSnackBar(
            const SnackBar(content: Text('请先恢复任务并设置未来的截止时间')),
          );
          return;
        }
        final choices = {
          ...ReminderPlanner.defaultPresetOffsetsSeconds,
          ...offsets,
        };
        var custom = '';
        String? error;
        var fieldVersion = 0;
        bool addMinutes() {
          if (custom.trim().isEmpty) return true;
          final minutes = int.tryParse(custom.trim()) ?? 0;
          if (minutes < 1 || minutes > 43200) {
            error = '请输入 1 到 43200 之间的分钟数';
            return false;
          }
          choices.add(minutes * 60);
          offsets.add(minutes * 60);
          custom = '';
          error = null;
          fieldVersion++;
          return true;
        }

        final saved = await showDialog<bool>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (_, refresh) => AlertDialog(
              title: const Text('本任务提醒'),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('取消全部勾选可关闭提醒，已过的时间不会补发。'),
                  for (final seconds in choices)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        ReminderPlanner.formatOffsetSecondsLabel(seconds),
                      ),
                      value: offsets.contains(seconds),
                      onChanged: (v) => refresh(() {
                        if (v == true) {
                          offsets.add(seconds);
                        } else {
                          offsets.remove(seconds);
                        }
                      }),
                    ),
                  TextField(
                    key: ValueKey(fieldVersion),
                    keyboardType: TextInputType.number,
                    onChanged: (v) => custom = v,
                    decoration: InputDecoration(
                      labelText: '自定义提前分钟',
                      hintText: '1 至 43200',
                      errorText: error,
                      suffixIcon: IconButton(
                        tooltip: '添加',
                        icon: const Icon(Icons.add),
                        onPressed: () {
                          refresh(() {
                            addMinutes();
                          });
                        },
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    if (addMinutes()) {
                      Navigator.pop(dialog, true);
                    } else {
                      refresh(() {});
                    }
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ),
        );
        if (saved != true) return;
      } else if (field == '开始时间' || field == '截止时间') {
        final current = field == '开始时间' ? start : end;
        final date = await showDatePicker(
          context: context,
          initialDate: current,
          firstDate: DateTime(1900),
          lastDate: DateTime(2200),
        );
        if (date == null || !context.mounted) return;
        final time = await showTimePicker(
          context: context,
          initialTime: TimeOfDay.fromDateTime(current),
        );
        if (time == null) return;
        final value = DateTime(
          date.year,
          date.month,
          date.day,
          time.hour,
          time.minute,
        );
        if (field == '开始时间') {
          start = value;
        } else {
          end = value;
        }
        if (end.isBefore(start)) {
          if (messenger.mounted) {
            messenger.showSnackBar(
              const SnackBar(content: Text('截止时间不能早于开始时间')),
            );
          }
          return;
        }
      } else {
        var text = field == '任务名称' ? title : description ?? '';
        final value = await showDialog<String>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(field),
            content: TextFormField(
              initialValue: text,
              autofocus: true,
              maxLines: field == '任务名称' ? 2 : 5,
              onChanged: (v) => text = v,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, text.trim()),
                child: const Text('保存'),
              ),
            ],
          ),
        );
        if (value == null) return;
        if (field == '任务名称') {
          if (value.isEmpty) return;
          title = value;
        } else {
          description = value;
        }
      }
      if (!context.mounted) return;
      await actions.updateTask(
        taskId: task.id,
        title: title,
        courseName: task.courseName,
        description: description,
        startAtLocal: start,
        startTimeOrigin: field == '开始时间' ? 'user' : task.row.startTimeOrigin,
        deadlineAtLocal: end,
        quadrant: task.quadrant,
        reminderOffsetsSeconds: offsets.toList(),
        remindersEnabled: offsets.isNotEmpty,
      );
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('更新任务或提醒失败，请检查任务详情')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksAsync = ref.watch(tasksStreamProvider);
    final nowLocal = ref.watch(liveNowProvider).value ?? DateTime.now();
    final storage = ref.read(privateAssetStorageProvider);

    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/tasks');
            }
          },
        ),
        title: const Text('任务详情'),
      ),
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
            void edit(String field) {
              _edit(context, ref, task, field);
            }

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
                            child: InkWell(
                              onTap: () => edit('任务名称'),
                              child: Text(
                                task.title,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                ),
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
                                onTap: () => edit('开始时间'),
                                value: formatDateTimeFull(task.startAtLocal),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.flag_outlined,
                                label: '截止时间',
                                onTap: () => edit('截止时间'),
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
                                onTap: () => edit('任务分类'),
                                value: quadrant?.label ?? '暂未分类',
                                valueColor: TaskLensColors.quadrantAccent(
                                  quadrant,
                                ),
                              ),
                              const Divider(height: 18),
                              _DetailRow(
                                icon: Icons.notifications_active_outlined,
                                label: '提醒设置',
                                onTap: () => edit('提醒设置'),
                                value: task.reminders.isEmpty
                                    ? '无未来提醒节点'
                                    : task.reminders
                                          .map(
                                            (r) =>
                                                ReminderPlanner.formatOffsetSecondsLabel(
                                                  task.reminderOffsetSecondsFor(
                                                    r,
                                                  ),
                                                ),
                                          )
                                          .join(' · '),
                              ),
                              if (Platform.isAndroid && !task.isCompleted)
                                _TaskVibration(taskId: task.id),
                              if (!task.isCompleted &&
                                  task.reminders.any(
                                    (r) =>
                                        r.triggerAtUtcMs >
                                        nowLocal.millisecondsSinceEpoch,
                                  ))
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton.icon(
                                    icon: const Icon(
                                      Icons.notifications_off_outlined,
                                    ),
                                    label: const Text('关闭此任务后续提醒'),
                                    onPressed: () async {
                                      try {
                                        await ref
                                            .read(taskActionsProvider)
                                            .muteTask(
                                              task.id,
                                              task.row.scheduleRevision,
                                            );
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                '已关闭后续提醒，可点提醒设置重新开启',
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (_) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text('关闭失败，请核对提醒设置'),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Card(
                        child: InkWell(
                          onTap: () => edit('任务描述'),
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
                                Text(task.description ?? '点击添加描述'),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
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
                            if (context.mounted) {
                              if (context.canPop()) {
                                context.pop();
                              } else {
                                context.go('/tasks');
                              }
                            }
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
    this.onTap,
    this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Row(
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
            if (onTap != null) const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }
}

class _TaskVibration extends ConsumerWidget {
  const _TaskVibration({required this.taskId});
  final String taskId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(taskMutedProvider(taskId)).value;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('此任务振动'),
      subtitle: Text(muted == true ? '已关闭，仍保留提醒通知' : '跟随全局振动设置'),
      value: muted != true,
      onChanged: muted == null
          ? null
          : (enabled) async {
              try {
                await AndroidDelivery.taskMuted(taskId, muted: !enabled);
                if (context.mounted) {
                  ref.invalidate(taskMutedProvider(taskId));
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('振动设置未更新')));
                }
              }
            },
    );
  }
}
