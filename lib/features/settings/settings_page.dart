import 'package:tasklens/services/update_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/features/settings/vision_settings.dart';
import 'package:tasklens/app/theme.dart';

import 'package:tasklens/features/tasks/task_providers.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assetsCount = ref.watch(sourceAssetsProvider).value?.length ?? 0;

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
                    icon: Icons.cloud_sync_outlined,
                    title: '账号与云备份',
                    subtitle: '绑定邮箱、云端备份与换机恢复（免费，不含图片）',
                    onTap: () => context.push('/settings/account'),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.notifications_active_outlined,
                    title: '提醒设置',
                    subtitle: '提醒节点、声音与震动',
                    onTap: () => context.push('/settings/reminders'),
                  ),
                  const Divider(height: 1),
                  _SettingsTile(
                    icon: Icons.auto_awesome_outlined,
                    title: '云端识图（可选）',
                    subtitle: 'DeepSeek · 粘贴并保存密钥',
                    onTap: () => Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const VisionSettings()),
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
                    subtitle: '通知、准时提醒与截图隐私',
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
                  '版本：1.2',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '面向大学生的本地优先任务与截止提醒助手。支持 AI 识图、分享和粘贴导入。',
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
  bool checking = false;
  String? status;
  Future<void> _check() async {
    if (checking) return;
    setState(() {
      checking = true;
      status = null;
    });
    try {
      final info = await UpdateCheck.checkDetailed();
      if (!mounted) return;
      if (info == null) {
        status = '暂无更新的正式版本';
        return;
      }
      status = '发现新版 ${info.tag}';
      final highlightsText = info.highlights.isEmpty
          ? ''
          : '\n\n本次更新：\n${info.highlights.map((h) => '• $h').join('\n')}';
      final go = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('发现新版 ${info.tag}'),
          content: Text(
            '前往 TaskLens 官网下载页获取新版 APK 即可覆盖安装，请保留原应用。$highlightsText',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('稍后'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('前往官网下载'),
            ),
          ],
        ),
      );
      if (go == true && mounted) await UpdateCheck.open(info.downloadPageUrl);
    } on FormatException catch (e) {
      status = e.message;
    } catch (_) {
      status = '无法检查更新或打开发布页，请检查网络和浏览器';
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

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
                'TaskLens 1.2 · 本地优先，可选云备份',
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              TextButton.icon(
                onPressed: checking ? null : _check,
                icon: const Icon(Icons.system_update_alt),
                label: Text(checking ? '正在检查…' : '检查更新'),
              ),
              if (status != null) Text(status!),
            ],
          ),
        ),
      ),
    );
  }
}
