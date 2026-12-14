import 'package:flutter/material.dart';

enum ItemAction { edit, select, delete }

Future<ItemAction?> itemActions(
  BuildContext context,
  String title, {
  bool multi = false,
  bool plan = false,
  bool editable = true,
}) => showModalBottomSheet<ItemAction>(
  context: context,
  useRootNavigator: true,
  showDragHandle: true,
  builder: (ctx) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
          ),
          if (editable)
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: Text(plan ? '编辑打卡计划' : '编辑任务'),
              onTap: () => Navigator.pop(ctx, ItemAction.edit),
            ),
          if (multi)
            ListTile(
              leading: const Icon(Icons.checklist),
              title: const Text('批量选择'),
              onTap: () => Navigator.pop(ctx, ItemAction.select),
            ),
          ListTile(
            textColor: Theme.of(ctx).colorScheme.error,
            iconColor: Theme.of(ctx).colorScheme.error,
            leading: const Icon(Icons.delete_outline),
            title: Text(plan ? '删除打卡计划' : '删除任务'),
            onTap: () => Navigator.pop(ctx, ItemAction.delete),
          ),
          const Divider(height: 1),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
      ),
    ),
  ),
);
