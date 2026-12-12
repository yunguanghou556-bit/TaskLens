import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class PrivacyPermissionsPage extends ConsumerStatefulWidget {
  const PrivacyPermissionsPage({super.key});

  @override
  ConsumerState<PrivacyPermissionsPage> createState() =>
      _PrivacyPermissionsPageState();
}

class _PrivacyPermissionsPageState extends ConsumerState<PrivacyPermissionsPage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(permissionStateProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final permAsync = ref.watch(permissionStateProvider);
    final gateway = ref.read(reminderGatewayProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('隐私与权限')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          permAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => TextButton(
              onPressed: () => ref.invalidate(permissionStateProvider),
              child: const Text('重新检查权限'),
            ),
            data: (p) => Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: const Text('任务通知'),
                    subtitle: Text(p.canShowNotifications ? '已开启' : '未开启，点击检查'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      if (!p.postNotificationsGranted) {
                        await gateway.requestNotificationPermission();
                      } else if (p.notificationsEnabled) {
                        await gateway.openNotificationChannelSettings();
                      } else {
                        await gateway.openAppNotificationSettings();
                      }
                      if (mounted) {
                        ref.invalidate(permissionStateProvider);
                      }
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.alarm),
                    title: const Text('精确闹钟'),
                    subtitle: Text(
                      p.exactAlarmAllowed ? '已允许准时提醒' : '未授权，提醒可能延迟',
                    ),
                    onTap: p.exactAlarmAllowed
                        ? null
                        : gateway.requestExactAlarmAccess,
                  ),
                ],
              ),
            ),
          ),
          const Card(
            child: ListTile(
              title: Text('本地优先隐私承诺'),
              subtitle: Text(
                '任务保存在本机。粘贴的回复在本机解析。使用 AI 时，仅在你确认或主动分享后发送图片。密钥保存在设备安全存储中。',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
