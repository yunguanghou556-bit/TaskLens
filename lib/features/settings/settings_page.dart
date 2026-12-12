import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/features/settings/vision_settings.dart';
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
        title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w700)),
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
                    icon: Icons.auto_awesome_outlined,
                    title: 'AI 截图识别',
                    subtitle: '豆包或 DeepSeek · 模型和密钥',
                    onTap: () => Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const VisionSettings()),
                    ),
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
                    onTap: () => _showAboutDialog(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _VersionInfoCard(
              onOpenDiagnostics: () => context.push('/m0-spike'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAboutDialog(BuildContext context) {
    var tapCount = 0;
    DateTime? lastTap;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('关于 TaskLens'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () {
                final now = DateTime.now();
                if (lastTap == null ||
                    now.difference(lastTap!) > const Duration(seconds: 2)) {
                  tapCount = 1;
                } else {
                  tapCount++;
                }
                lastTap = now;
                if (tapCount >= 5) {
                  Navigator.of(dialogContext).pop();
                  context.push('/m0-spike');
                }
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '版本：V1.0 (0.1.0+1)',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '面向大学生的本地优先任务与截止提醒助手。支持离线 OCR，也可确认后发送截图给所选 AI 服务。',
              style: TextStyle(fontSize: 13, height: 1.5),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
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
            Text('数据库路径：\n$dbPath', style: const TextStyle(fontSize: 12)),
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

class _VersionInfoCard extends StatefulWidget {
  const _VersionInfoCard({required this.onOpenDiagnostics});

  final VoidCallback onOpenDiagnostics;

  @override
  State<_VersionInfoCard> createState() => _VersionInfoCardState();
}

class _VersionInfoCardState extends State<_VersionInfoCard> {
  int _tapCount = 0;
  DateTime? _lastTap;

  void _handleTap() {
    final now = DateTime.now();
    if (_lastTap == null ||
        now.difference(_lastTap!) > const Duration(seconds: 2)) {
      _tapCount = 1;
    } else {
      _tapCount++;
    }
    _lastTap = now;
    if (_tapCount >= 5) {
      _tapCount = 0;
      widget.onOpenDiagnostics();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: _handleTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '版本信息',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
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
    );
  }
}
