import 'dart:io';
import 'package:tasklens/services/reminders/android_delivery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/domain/services/reminder_planner.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class ReminderSettingsPage extends ConsumerStatefulWidget {
  const ReminderSettingsPage({super.key});

  @override
  ConsumerState<ReminderSettingsPage> createState() =>
      _ReminderSettingsPageState();
}

class _ReminderSettingsPageState extends ConsumerState<ReminderSettingsPage>
    with WidgetsBindingObserver {
  bool _auto = false;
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

  Future<void> _open({bool auto = false}) async {
    final opened = await AndroidDelivery.openSettings(auto: auto);
    if (!opened && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请在系统设置中找到 TaskLens 的应用信息')));
    }
  }

  static const List<int> _presetOffsetsSeconds =
      ReminderPlanner.defaultPresetOffsetsSeconds;

  ReminderPreferences? _prefs;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    final auto = await AndroidDelivery.hasAutoStartShortcut();
    final loaded = await ref.read(reminderPreferencesProvider.future);
    if (!mounted) return;
    setState(() {
      _auto = auto;
      _prefs = loaded;
    });
  }

  Future<void> _save(ReminderPreferences next) async {
    setState(() {
      _prefs = next;
    });
    await ref.read(taskActionsProvider).saveReminderPreferences(next);
  }

  Future<void> _addCustomOffsetDialog() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final controller = TextEditingController();
    var useSeconds = false;
    final offsetSec = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('添加自定义提醒节点'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('提前分钟')),
                  ButtonSegment(value: true, label: Text('提前秒数')),
                ],
                selected: {useSeconds},
                onSelectionChanged: (set) =>
                    setDialogState(() => useSeconds = set.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: useSeconds ? '提前秒数（1~3600）' : '提前分钟数（1~43200）',
                  hintText: useSeconds
                      ? '例如：30（代表提前 30 秒）'
                      : '例如：120（代表提前 2 小时）',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final val = int.tryParse(controller.text.trim());
                if (val == null || val <= 0) return;
                if (useSeconds && val <= 3600) {
                  Navigator.of(context).pop(val);
                } else if (!useSeconds && val <= 43200) {
                  Navigator.of(context).pop(val * 60);
                }
              },
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (offsetSec != null) {
      final updated = <int>{...prefs.defaultOffsetsSeconds, offsetSec}.toList()
        ..sort((a, b) => b.compareTo(a));
      await _save(prefs.copyWith(defaultOffsetsSeconds: updated));
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    final permAsync = ref.watch(permissionStateProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('提醒设置')),
      body: SafeArea(
        child: prefs == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Card(
                    child: SwitchListTile(
                      title: const Text(
                        '任务提醒',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text('在截止前按节点发送本地通知提醒'),
                      value: prefs.remindersEnabled,
                      onChanged: (val) =>
                          _save(prefs.copyWith(remindersEnabled: val)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '默认提醒节点',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ..._presetOffsetsSeconds.map((offsetSec) {
                          final checked = prefs.defaultOffsetsSeconds.contains(
                            offsetSec,
                          );
                          return CheckboxListTile(
                            title: Text(
                              ReminderPlanner.formatOffsetSecondsLabel(
                                offsetSec,
                              ),
                            ),
                            subtitle: Text(
                              offsetSec == 0
                                  ? '到达截止时间立即触发提醒'
                                  : '截止前 ${offsetSec ~/ 60} 分钟',
                            ),
                            activeColor: TaskLensColors.brandPurple,
                            value: checked,
                            onChanged: (val) {
                              final set = {...prefs.defaultOffsetsSeconds};
                              if (val == true) {
                                set.add(offsetSec);
                              } else {
                                set.remove(offsetSec);
                              }
                              final sorted = set.toList()
                                ..sort((a, b) => b.compareTo(a));
                              _save(
                                prefs.copyWith(defaultOffsetsSeconds: sorted),
                              );
                            },
                          );
                        }),
                        ...prefs.defaultOffsetsSeconds
                            .where((o) => !_presetOffsetsSeconds.contains(o))
                            .map(
                              (custom) => ListTile(
                                leading: const Icon(
                                  Icons.schedule_rounded,
                                  color: TaskLensColors.brandPurple,
                                ),
                                title: Text(
                                  ReminderPlanner.formatOffsetSecondsLabel(
                                    custom,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () {
                                    final next = prefs.defaultOffsetsSeconds
                                        .where((e) => e != custom)
                                        .toList();
                                    _save(
                                      prefs.copyWith(
                                        defaultOffsetsSeconds: next,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(
                            Icons.add_alarm_rounded,
                            color: TaskLensColors.brandPurple,
                          ),
                          title: const Text('自定义提醒'),
                          subtitle: const Text('添加更多提前分钟数或秒数'),
                          trailing: const Icon(Icons.add),
                          onTap: _addCustomOffsetDialog,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '提醒方式与系统渠道',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        if (permAsync.value?.canShowNotifications == false)
                          ListTile(
                            leading: const Icon(
                              Icons.notifications_off_outlined,
                            ),
                            title: const Text('系统通知或当前渠道已关闭'),
                            subtitle: const Text('点击检查通知权限，否则可能无法收到提醒'),
                            onTap: () async {
                              final gateway = ref.read(reminderGatewayProvider);
                              if (permAsync.value?.postNotificationsGranted ==
                                  false) {
                                await gateway.requestNotificationPermission();
                              } else {
                                await gateway.openAppNotificationSettings();
                              }
                              if (mounted) {
                                ref.invalidate(permissionStateProvider);
                              }
                            },
                          ),
                        ListTile(
                          leading: const Icon(Icons.schedule),
                          title: const Text('精确闹钟'),
                          subtitle: Text(
                            permAsync.value?.exactAlarmAllowed == true
                                ? '已允许'
                                : '未确认授权，提醒可能延迟，点击检查',
                          ),
                          onTap: () => ref
                              .read(reminderGatewayProvider)
                              .requestExactAlarmAccess(),
                        ),
                        if (Platform.isAndroid)
                          ListTile(
                            leading: const Icon(Icons.battery_saver_outlined),
                            title: const Text('后台运行与省电设置'),
                            subtitle: const Text(
                              '若锁屏或划掉应用后提醒延迟，请检查应用电池限制、后台运行和自启动权限',
                            ),
                            onTap: () => _open(),
                          ),
                        if (_auto)
                          ListTile(
                            leading: const Icon(Icons.power_settings_new),
                            title: const Text('小米后台自启动'),
                            subtitle: const Text(
                              '请允许 TaskLens 自启动。若跳转失败，请在系统设置搜索“自启动”',
                            ),
                            onTap: () => _open(auto: true),
                          ),
                        ListTile(
                          leading: const Icon(Icons.music_note_outlined),
                          title: const Text('提醒声音与横幅'),
                          subtitle: permAsync.when(
                            data: (p) => Text(
                              '渠道 ${p.channelId} · 声音=${p.channelHasSound ? "开启" : "静音"} · 震动=${p.channelVibrationEnabled ? "开启" : "关闭"}',
                            ),
                            loading: () => const Text('正在读取系统渠道状态...'),
                            error: (_, __) => const Text('点击进入系统通知渠道设置'),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => ref
                              .read(reminderGatewayProvider)
                              .openNotificationChannelSettings(),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(Icons.vibration_rounded),
                          title: const Text('震动'),
                          subtitle: const Text('通知到达时请求三段振动，受系统声音和勿扰设置影响'),
                          value: prefs.vibrationEnabled,
                          onChanged: (val) =>
                              _save(prefs.copyWith(vibrationEnabled: val)),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.vibration),
                          title: const Text('立即测试振动'),
                          subtitle: const Text('按当前提醒方式测试三段振动'),
                          onTap: () async {
                            final message = await AndroidDelivery.testPulse();
                            if (context.mounted) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text(message)));
                            }
                          },
                        ),
                        SwitchListTile(
                          secondary: const Icon(Icons.alarm_rounded),
                          title: const Text('使用系统闹钟提醒'),
                          subtitle: const Text(
                            '所有提醒节点使用闹钟音量。允许精确闹钟后，系统可能显示下一次闹钟',
                          ),
                          value: prefs.urgentAlarmModeEnabled,
                          onChanged: (val) => _save(
                            prefs.copyWith(urgentAlarmModeEnabled: val),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
