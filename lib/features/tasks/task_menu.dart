import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/widgets/item_actions.dart';
import 'task_editor_page.dart';
import 'task_providers.dart';

Future<void> taskMenu(
  BuildContext context,
  WidgetRef ref,
  String id,
  String title, {
  VoidCallback? select,
}) async {
  final action = await itemActions(context, title, multi: select != null);
  if (!context.mounted || action == null) return;
  if (action == ItemAction.select) {
    select?.call();
    return;
  }
  if (action == ItemAction.edit) {
    final task = await ref.read(appDatabaseProvider).getTaskById(id);
    if (task != null && context.mounted) {
      context.push('/task/$id/edit', extra: TaskEditorArgs(existingTask: task));
    }
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('确认删除任务？'),
      content: Text('将删除「$title」，取消相关提醒，并清理不再使用的任务截图。'),
      scrollable: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (ok == true && context.mounted) {
    await ref.read(taskActionsProvider).deleteTask(id, context: context);
  }
}
