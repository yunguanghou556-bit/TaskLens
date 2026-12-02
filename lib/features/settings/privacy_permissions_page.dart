import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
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
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '系统提醒权限状态',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    permAsync.when(
                      loading: () => const LinearProgressIndicator(),
                      error: (e, _) => Text('读取失败: ${e.runtimeType}'),
                      data: (p) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '通知总开关：${p.notificationsEnabled ? "已开启" : "已关闭"}',
                          ),
                          Text(
                            'POST_NOTIFICATIONS：${p.postNotificationsGranted ? "已授权" : "未授权"}',
                          ),
                          Text(
                            '精确闹钟权限：${p.exactAlarmAllowed ? "已授权" : "未授权（将自动降级）"}',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonal(
                          onPressed: () async {
                            await gateway.requestNotificationPermission();
                            ref.invalidate(permissionStateProvider);
                          },
                          child: const Text('申请/检查通知权限'),
                        ),
                        OutlinedButton(
                          onPressed: () =>
                              gateway.openAppNotificationSettings(),
                          child: const Text('应用通知总设置'),
                        ),
                        OutlinedButton(
                          onPressed: () => gateway.requestExactAlarmAccess(),
                          child: const Text('精确闹钟授权'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.battery_saver_rounded,
                          color: TaskLensColors.brandPurple,
                        ),
                        SizedBox(width: 8),
                        Text(
                          '国产机型重启恢复与自启动引导',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 8),
                    Text(
                      '部分国产手机（荣耀、华为、小米、OPPO、vivo）默认会拦截重启开机广播（BOOT_COMPLETED）或限制后台唤醒。\n'
                      '为避免重启手机后未打开 App 时错过截止提醒，建议前往系统设置：\n'
                      '1. 允许 TaskLens「自启动 / 关联启动」；\n'
                      '2. 将电池优化 / 省电策略设为「无限制」。',
                      style: TextStyle(fontSize: 13, height: 1.5),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本地优先隐私承诺',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      '• Manifest 已移除 android.permission.INTERNET 权限；\n'
                      '• 中文 OCR 离线模型本地运行，任务与截图仅保存在私有目录；\n'
                      '• allowBackup="false" 且已配置 Android 11-/12+ 备份排除规则。',
                      style: TextStyle(fontSize: 13, height: 1.5),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              child: ListTile(
                leading: const Icon(
                  Icons.developer_mode_rounded,
                  color: TaskLensColors.brandPurple,
                ),
                title: const Text('M0 开发者技术诊断台'),
                subtitle: const Text('查看 SQLite WAL、OCR 三阶段探针与脱敏日志'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/m0-spike'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
