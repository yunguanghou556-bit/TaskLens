import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasksCount = ref.watch(tasksStreamProvider).value?.length ?? 0;
    final assetsCount = ref.watch(sourceAssetsProvider).value?.length ?? 0;
    final dbPath = ref.watch(databaseCanonicalPathProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '设置',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Card(
              child: Column(
                children: [
                  _SettingsTile(
                    icon: Icons.notifications_active_outlined,
                    title: '提醒设置',
                    subtitle: '提醒节点、声音与震动',
                    onTap: () => context.push('/settings/reminders'),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.storage_outlined,
                    title: '数据管理',
                    subtitle: '本地 SQLite 数据库（当前 $tasksCount 条任务）',
                    onTap: () => _showDataManagementDialog(
                      context,
                      dbPath: dbPath,
                      tasksCount: tasksCount,
                    ),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.photo_library_outlined,
                    title: '图片管理',
                    subtitle: '查看与清理私有目录任务截图（$assetsCount 张）',
                    onTap: () => context.push('/settings/images'),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.shield_outlined,
                    title: '隐私与权限',
                    subtitle: '权限状态、自启动引导与本地边界',
                    onTap: () => context.push('/settings/privacy'),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.info_outline_rounded,
                    title: '关于 TaskLens',
                    subtitle: 'Local-first 学习任务管理应用',
                    onTap: () => showAboutDialog(
                      context: context,
                      applicationName: 'TaskLens',
                      applicationVersion: 'V1.0 (0.1.0+1)',
                      children: const [
                        Text(
                          '面向大学生的本地优先任务与截止提醒助手。任务、截图与离线中文 OCR 均默认仅保存在本地设备，不上传云端。',
                        ),
                      ],
                    ),
                  ),
                ],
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
                      '版本信息',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'TaskLens V1.0 (0.1.0+1) · 本地离线优先',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDataManagementDialog(
    BuildContext context, {
    required String dbPath,
    required int tasksCount,
  }) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('本地数据管理'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前本地任务总数：$tasksCount'),
            const SizedBox(height: 8),
            Text(
              '数据库路径：\n$dbPath',
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            const Text(
              '说明：所有任务均以本地 SQLite 为单一事实源且禁用系统云备份。导入/导出本地加密备份功能将于后续版本开放。',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: TaskLensColors.brandPurpleSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: TaskLensColors.brandPurple, size: 20),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}
