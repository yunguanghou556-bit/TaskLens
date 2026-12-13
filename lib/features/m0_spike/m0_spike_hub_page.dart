import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:uuid/uuid.dart';

class M0SpikeHubPage extends ConsumerStatefulWidget {
  const M0SpikeHubPage({super.key});

  @override
  ConsumerState<M0SpikeHubPage> createState() => _M0SpikeHubPageState();
}

class _M0SpikeHubPageState extends ConsumerState<M0SpikeHubPage>
    with WidgetsBindingObserver {
  final Uuid _uuid = const Uuid();

  // M0-1 & M0-3 状态
  SqliteDiagnostics? _sqliteDiagnostics;
  String? _kotlinDbPath;
  bool? _pathsMatch;
  String _concurrencyStatus = '未运行并发测试';
  SpikeTaskScheduleRecord? _activeSpikeTask;
  NativeProjectionReadSnapshot? _lastProjectionSnapshot;

  // M0-4 提醒权限与状态
  ReminderPermissionState? _permissionState;
  String _reminderActionLog = '等待操作';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadInitialDiagnostics();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Android 13+ / 14+ 从系统设置页返回后必须重新检查通知总开关、POST_NOTIFICATIONS 与精确闹钟权限
      _refreshPermissions(logRefresh: true);
    }
  }

  void _showHint(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadInitialDiagnostics() async {
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    final dartCanonical = ref.read(databaseCanonicalPathProvider);

    try {
      final diag = await db.readSqliteDiagnostics();
      final kotlinPath = await gateway.getDatabaseCanonicalPath();
      final perm = await gateway.getPermissionState();
      final restoredTask = await db.loadLatestActiveSpikeTask();
      final restoredSnap = restoredTask == null
          ? null
          : await gateway.readProjectionForSpike(
              restoredTask.platformNotificationId,
            );
      if (!mounted) return;
      setState(() {
        _sqliteDiagnostics = diag;
        _kotlinDbPath = kotlinPath;
        _pathsMatch =
            p.canonicalize(dartCanonical) == p.canonicalize(kotlinPath);
        _permissionState = perm;
        _activeSpikeTask = restoredTask;
        _lastProjectionSnapshot = restoredSnap;
        if (restoredTask != null) {
          _reminderActionLog =
              '已从本地数据库恢复测试任务 id=${restoredTask.taskId}, notifId=${restoredTask.platformNotificationId}, rev=${restoredTask.scheduleRevision}';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reminderActionLog = '初始化诊断读取失败: ${e.runtimeType}';
      });
    }
  }

  Future<void> _refreshPermissions({bool logRefresh = false}) async {
    try {
      final perm = await ref.read(reminderGatewayProvider).getPermissionState();
      if (!mounted) return;
      setState(() {
        _permissionState = perm;
        if (logRefresh) {
          _reminderActionLog =
              '已刷新权限状态：通知总开关=${perm.notificationsEnabled}, POST_NOTIFICATIONS=${perm.postNotificationsGranted}, 精确闹钟=${perm.exactAlarmAllowed}';
        }
      });
    } catch (_) {
      // Ignore transient errors on resume
    }
  }

  Future<void> _requestNotificationPermission() async {
    try {
      final res = await ref
          .read(reminderGatewayProvider)
          .requestNotificationPermission();
      await _refreshPermissions();
      if (!mounted) return;
      final String msg = switch (res.outcome) {
        NotificationPermissionOutcome.granted => '已授予通知权限',
        NotificationPermissionOutcome.alreadyGranted => '通知权限及通知总开关均已开启',
        NotificationPermissionOutcome.openedSettings =>
          res.openedSettings
              ? '无法弹窗或总开关关闭，已跳转系统应用通知设置页，请开启后返回'
              : '无法自动打开系统通知设置页，请手动前往系统设置开启',
        NotificationPermissionOutcome.denied => '用户拒绝了通知权限请求，再次申请或前往设置可开启',
        NotificationPermissionOutcome.inProgress => '通知权限弹窗正在等待响应',
        NotificationPermissionOutcome.unknown => '通知权限请求完成，请确认上方最新状态',
      };
      setState(() {
        _reminderActionLog = msg;
      });
      _showHint(msg);
    } catch (e) {
      if (!mounted) return;
      final msg = '申请通知权限异常: ${e.runtimeType}';
      setState(() {
        _reminderActionLog = msg;
      });
      _showHint(msg);
    }
  }

  Future<void> _runSqliteConcurrencySpike() async {
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    setState(() {
      _concurrencyStatus = '正在执行 20 轮 Dart 写入 + Kotlin 只读并发验证...';
    });

    try {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final taskId = _uuid.v4();
      final created = await db.createSpikeTaskWithReminder(
        taskId: taskId,
        title: 'M0 并发测试任务',
        triggerAtUtcMs: nowMs + 60000,
        deadlineAtUtcMs: nowMs + 120000,
        zoneId: 'Asia/Shanghai',
      );

      var matchedReads = 0;
      for (var i = 0; i < 20; i++) {
        final writeFuture = db.bumpSpikeScheduleRevision(
          taskId: created.taskId,
          platformNotificationId: created.platformNotificationId,
          newTriggerAtUtcMs: nowMs + 60000 + (i * 1000),
          newDeadlineAtUtcMs: nowMs + 120000 + (i * 1000),
        );
        final readFuture = gateway.readProjectionForSpike(
          created.platformNotificationId,
        );
        final results = await Future.wait([writeFuture, readFuture]);
        final snap = results[1] as NativeProjectionReadSnapshot;
        if (snap.status == 'found' && snap.taskId == created.taskId) {
          matchedReads++;
        }
      }

      final latestSnap = await gateway.readProjectionForSpike(
        created.platformNotificationId,
      );

      if (!mounted) return;
      setState(() {
        _activeSpikeTask = created;
        _lastProjectionSnapshot = latestSnap;
        _concurrencyStatus =
            '并发测试完成：20/20 轮无崩溃与死锁，Kotlin 成功读取 $matchedReads/20 次，当前投影 revision=${latestSnap.scheduleRevision}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _concurrencyStatus = '并发测试异常: ${e.runtimeType}';
      });
    }
  }

  Future<void> _scheduleTestAlarm10s() async {
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final triggerMs = nowMs + 10000;
    final deadlineMs = nowMs + 30000;
    final taskId = _uuid.v4();

    final record = await db.createSpikeTaskWithReminder(
      taskId: taskId,
      title: 'M0 10秒闹钟验证任务',
      triggerAtUtcMs: triggerMs,
      deadlineAtUtcMs: deadlineMs,
      zoneId: 'Asia/Shanghai',
    );

    final result = await gateway.upsert(
      ReminderSchedule(
        platformNotificationId: record.platformNotificationId,
        taskId: record.taskId,
        scheduleRevision: record.scheduleRevision,
        triggerAtUtcMs: triggerMs,
        titleSnapshot: 'M0 提醒验证',
        bodySnapshot: '点击通知可深链进入 taskId=${record.taskId}',
      ),
    );
    final snap = await gateway.readProjectionForSpike(
      record.platformNotificationId,
    );

    if (!mounted) return;
    setState(() {
      _activeSpikeTask = record;
      _lastProjectionSnapshot = snap;
      _reminderActionLog =
          '已调度 10 秒后提醒 id=${record.platformNotificationId}, rev=${record.scheduleRevision}, 状态=${result.status.wireValue}${result.reason != null ? " (${result.reason})" : ""}';
    });
  }

  Future<void> _bumpRevisionToInterceptOldAlarm() async {
    final current = _activeSpikeTask;
    if (current == null) {
      const msg = '当前无活动测试任务，请先点击「调度 10s 测试提醒」';
      setState(() {
        _reminderActionLog = msg;
      });
      _showHint(msg);
      return;
    }
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final newRev = await db.bumpSpikeScheduleRevision(
      taskId: current.taskId,
      platformNotificationId: current.platformNotificationId,
      newTriggerAtUtcMs: nowMs + 25000,
      newDeadlineAtUtcMs: nowMs + 60000,
    );
    final snap = await gateway.readProjectionForSpike(
      current.platformNotificationId,
    );
    if (!mounted) return;
    setState(() {
      _activeSpikeTask = SpikeTaskScheduleRecord(
        taskId: current.taskId,
        platformNotificationId: current.platformNotificationId,
        scheduleRevision: newRev,
        triggerAtUtcMs: nowMs + 25000,
        deadlineAtUtcMs: nowMs + 60000,
        isCompleted: false,
      );
      _lastProjectionSnapshot = snap;
      _reminderActionLog =
          '已递增数据库 projection revision -> $newRev（旧 PendingIntent 若触发将被 Receiver 拦截；如需排新闹钟请点 reconcile）';
    });
  }

  Future<void> _completeActiveSpikeTask() async {
    final current = _activeSpikeTask;
    if (current == null) {
      const msg = '当前无活动测试任务，请先点击「调度 10s 测试提醒」';
      setState(() {
        _reminderActionLog = msg;
      });
      _showHint(msg);
      return;
    }
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    final cancelledIds = await db.markSpikeTaskCompleted(current.taskId);
    for (final id in cancelledIds) {
      await gateway.cancel(id);
    }
    final snap = await gateway.readProjectionForSpike(
      current.platformNotificationId,
    );
    if (!mounted) return;
    setState(() {
      _activeSpikeTask = null;
      _lastProjectionSnapshot = snap;
      _reminderActionLog =
          '已完成测试任务并取消系统闹钟 ids=$cancelledIds（active=${snap.active}, isCompleted=${snap.isCompleted}）';
    });
  }

  Future<void> _deleteActiveSpikeTask() async {
    final current = _activeSpikeTask;
    if (current == null) {
      const msg = '当前无活动测试任务，请先点击「调度 10s 测试提醒」';
      setState(() {
        _reminderActionLog = msg;
      });
      _showHint(msg);
      return;
    }
    final db = ref.read(appDatabaseProvider);
    final gateway = ref.read(reminderGatewayProvider);
    final deletedIds = await db.deleteSpikeTask(current.taskId);
    for (final id in deletedIds) {
      await gateway.cancel(id);
    }
    final snap = await gateway.readProjectionForSpike(
      current.platformNotificationId,
    );
    if (!mounted) return;
    setState(() {
      _activeSpikeTask = null;
      _lastProjectionSnapshot = snap;
      _reminderActionLog =
          '已硬删除测试任务并清理提醒与投影 ids=$deletedIds（Kotlin 查询投影状态=${snap.status}）';
    });
  }

  Future<void> _reconcileAll() async {
    final outcome = await ref.read(reminderGatewayProvider).reconcile();
    if (!mounted) return;
    setState(() {
      _reminderActionLog =
          '对账完成 status=${outcome.status}, totalFuture=${outcome.totalActiveFuture}, exact=${outcome.exactCount}, inexact=${outcome.inexactCount}, failed=${outcome.failedCount}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final logger = ref.watch(sanitizedLoggerProvider);
    final dartCanonical = ref.watch(databaseCanonicalPathProvider);
    final perm = _permissionState;

    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskLens M0 技术 Spike 验证台'),
        actions: [
          IconButton(
            tooltip: '刷新诊断',
            onPressed: _loadInitialDiagnostics,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildBanner(context),
            const SizedBox(height: 12),
            _buildSectionCard(
              context,
              title: 'M0-1 / M0-3：SQLite 固定路径与 WAL 并发',
              children: [
                Text('Dart Canonical Path: $dartCanonical'),
                Text('Kotlin Canonical Path: ${_kotlinDbPath ?? "加载中..."}'),
                Text(
                  '路径完全一致: ${_pathsMatch == null ? "未知" : (_pathsMatch! ? "PASS" : "FAIL")}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: _pathsMatch == true
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.error,
                  ),
                ),
                const Divider(),
                Text(
                  'SQLite 版本: ${_sqliteDiagnostics?.sqliteVersion ?? "-"} | '
                  'journal_mode=${_sqliteDiagnostics?.journalMode ?? "-"} | '
                  'foreign_keys=${_sqliteDiagnostics?.foreignKeysEnabled ?? "-"} | '
                  'busy_timeout=${_sqliteDiagnostics?.busyTimeoutMs ?? "-"}ms',
                ),
                const SizedBox(height: 8),
                Text(_concurrencyStatus),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: _runSqliteConcurrencySpike,
                      child: const Text('运行 20 轮并发读写测试'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildSectionCard(
              context,
              title: 'M0-4：Android 原生提醒与权限降级 Spike',
              children: [
                if (perm != null) ...[
                  Text('Android SDK: ${perm.sdkInt} | 渠道: ${perm.channelId}'),
                  Text(
                    '通知总开关: ${perm.notificationsEnabled ? "已开启" : "已关闭"} | '
                    'POST_NOTIFICATIONS: ${perm.postNotificationsGranted ? "已授权" : "未授权"}'
                    '${perm.sdkInt >= 33 && !perm.postNotificationsGranted ? " (rationale=${perm.shouldShowNotificationRationale})" : ""}',
                  ),
                  Text(
                    '精确闹钟权限 (SCHEDULE_EXACT_ALARM): ${perm.exactAlarmAllowed ? "已授权" : "未授权（将降级 setAndAllowWhileIdle）"}',
                  ),
                  Text(
                    '渠道存在: ${perm.channelExists} | 重要性: ${perm.channelImportance} | '
                    '声音: ${perm.channelHasSound} | 震动: ${perm.channelVibrationEnabled}',
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: _requestNotificationPermission,
                      child: const Text('申请通知权限'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        await ref
                            .read(reminderGatewayProvider)
                            .openAppNotificationSettings();
                      },
                      child: const Text('应用通知总设置'),
                    ),
                    OutlinedButton(
                      onPressed: () => ref
                          .read(reminderGatewayProvider)
                          .requestExactAlarmAccess(),
                      child: const Text('去授权精确闹钟'),
                    ),
                    OutlinedButton(
                      onPressed: () => ref
                          .read(reminderGatewayProvider)
                          .openNotificationChannelSettings(),
                      child: const Text('系统通知渠道设置'),
                    ),
                  ],
                ),
                const Divider(),
                Text(
                  _activeSpikeTask == null
                      ? '当前无活动测试任务（请先点击「调度 10s 测试提醒」）'
                      : '当前活动测试任务: id=${_activeSpikeTask!.taskId}, '
                            'notifId=${_activeSpikeTask!.platformNotificationId}, '
                            'rev=${_activeSpikeTask!.scheduleRevision}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _activeSpikeTask == null
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _scheduleTestAlarm10s,
                      child: const Text('调度 10s 测试提醒'),
                    ),
                    FilledButton.tonal(
                      onPressed: _bumpRevisionToInterceptOldAlarm,
                      child: const Text('递增 Revision 拦截旧提醒'),
                    ),
                    OutlinedButton(
                      onPressed: _completeActiveSpikeTask,
                      child: const Text('完成任务并取消'),
                    ),
                    OutlinedButton(
                      onPressed: _deleteActiveSpikeTask,
                      child: const Text('硬删除任务'),
                    ),
                    OutlinedButton(
                      onPressed: _reconcileAll,
                      child: const Text('执行对账 Reconcile'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('执行记录: $_reminderActionLog'),
                if (_lastProjectionSnapshot != null)
                  Text(
                    'Kotlin 只读投影快照: status=${_lastProjectionSnapshot!.status}, '
                    'id=${_lastProjectionSnapshot!.platformNotificationId}, '
                    'rev=${_lastProjectionSnapshot!.scheduleRevision}, '
                    'active=${_lastProjectionSnapshot!.active}, '
                    'completed=${_lastProjectionSnapshot!.isCompleted}',
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _buildSectionCard(
              context,
              title: '脱敏诊断日志（不含 个人信息）',
              children: [
                Text('当前记录条数: ${logger.entries.length}'),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    logger.entries.isEmpty ? '暂无诊断日志' : logger.exportReport(),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBanner(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '当前为 TaskLens M0 技术 Spike 阶段（仅验证原生构建、16 KB 对齐、SQLite WAL 并发与 AlarmManager 投影校验，不包含完整业务 UI）。',
        style: TextStyle(
          color: Theme.of(context).colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}
