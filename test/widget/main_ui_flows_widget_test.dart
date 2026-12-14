import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/app/app.dart';
import 'package:tasklens/app/router.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';

class _TestReminderGateway implements ReminderGateway {
  final List<int> cancelled = [];
  int reconcileCalls = 0;
  void Function(String taskId)? deepLinkHandler;

  @override
  Future<void> cancel(int platformNotificationId) async {
    cancelled.add(platformNotificationId);
  }

  @override
  Future<String?> consumeInitialDeepLinkTaskId() async => null;

  @override
  Future<String> getDatabaseCanonicalPath() async =>
      '/data/user/0/com.tasklens.app/databases/tasklens.sqlite';

  @override
  Future<ReminderPermissionState> getPermissionState() async {
    return const ReminderPermissionState(
      notificationsEnabled: true,
      postNotificationsGranted: true,
      exactAlarmAllowed: true,
      channelId: 'task_deadline_reminders',
      channelExists: true,
      channelImportance: 4,
      channelHasSound: true,
      channelVibrationEnabled: true,
      sdkInt: 36,
    );
  }

  @override
  Future<bool> openAppNotificationSettings() async => true;

  @override
  Future<void> openNotificationChannelSettings() async {}

  @override
  Future<NativeProjectionReadSnapshot> readProjectionForSpike(
    int platformNotificationId,
  ) async {
    return const NativeProjectionReadSnapshot(status: 'not_found');
  }

  @override
  Future<ReconcileResult> reconcile() async {
    reconcileCalls++;
    return const ReconcileResult(
      totalActiveFuture: 0,
      scheduledCount: 0,
      exactCount: 0,
      inexactCount: 0,
      failedCount: 0,
      status: 'ok',
    );
  }

  @override
  Future<void> requestExactAlarmAccess() async {}

  @override
  Future<NotificationPermissionRequestResult>
  requestNotificationPermission() async {
    return const NotificationPermissionRequestResult(
      outcome: NotificationPermissionOutcome.alreadyGranted,
      granted: true,
      notificationsEnabled: true,
      openedSettings: false,
    );
  }

  @override
  void setDeepLinkHandler(void Function(String taskId)? handler) {
    deepLinkHandler = handler;
  }

  @override
  Future<ScheduleResult> upsert(ReminderSchedule schedule) async {
    return const ScheduleResult(status: ScheduleStatus.exactScheduled);
  }
}

void main() {
  test('关闭后续只影响指定版本的单项任务，不改变完成状态', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final gateway = _TestReminderGateway();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        reminderGatewayProvider.overrideWithValue(gateway),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final actions = container.read(taskActionsProvider);
    final now = DateTime.now();
    Future<String> create(String name) => actions.createTask(
      title: name,
      startAtLocal: now,
      startTimeOrigin: 'user',
      deadlineAtLocal: now.add(const Duration(days: 2)),
      reminderOffsetsSeconds: const [3600, 1800, 0],
      remindersEnabled: true,
    );
    final first = await create('数电');
    final second = await create('物理');
    final revision = (await db.getTaskById(first))!.row.scheduleRevision;
    await actions.muteTask(first, revision - 1);
    expect(gateway.cancelled, isEmpty);
    await actions.muteTask(first, revision);
    final updated = (await db.getTaskById(first))!;
    expect(updated.reminders, isEmpty);
    expect(updated.isCompleted, isFalse);
    expect((await db.getTaskById(second))!.reminders, hasLength(3));
    expect(gateway.cancelled.toSet(), hasLength(3));
  });
  testWidgets(
    'renders 5-tab navigation, empty dashboard, and navigates across all tabs',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final gateway = _TestReminderGateway();

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            databaseCanonicalPathProvider.overrideWithValue(
              '/data/user/0/com.tasklens.app/databases/tasklens.sqlite',
            ),
            reminderGatewayProvider.overrideWithValue(gateway),
            initialDeepLinkTaskIdProvider.overrideWithValue(null),
          ],
          child: const TaskLensApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('TaskLens'), findsOneWidget);
      expect(find.text('上传任务截图'), findsOneWidget);
      expect(find.text('手动创建任务'), findsOneWidget);
      expect(find.text('当前暂无待办任务'), findsOneWidget);

      final plus = find.byTooltip('添加打卡计划');
      await tester.ensureVisible(plus);
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(find.text('关联已有任务'), findsOneWidget);
      expect(find.text('新建独立打卡'), findsOneWidget);
      await tester.ensureVisible(find.text('早起'));
      await tester.tap(find.text('早起'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存计划'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('打卡'));
      await tester.tap(find.text('打卡'));
      await tester.pumpAndSettle();
      expect(find.textContaining('今日打卡  1/1'), findsOneWidget);
      await tester.tap(find.text('任务'));
      await tester.pumpAndSettle();
      expect(find.text('搜索任务名称或课程...'), findsOneWidget);

      await tester.tap(find.text('四象限'));
      await tester.pumpAndSettle();
      expect(find.text('重要且紧急'), findsOneWidget);
      expect(find.text('项待完成'), findsNWidgets(4));
      await tester.tap(find.text('重要且紧急'));
      await tester.pumpAndSettle();
      expect(find.text('这个象限暂无待办任务'), findsOneWidget);
      await tester.tap(find.text('返回四象限'));
      await tester.pumpAndSettle();
      expect(find.text('未分类任务 (0)'), findsOneWidget);

      await tester.tap(find.text('统计'));
      await tester.pumpAndSettle();
      expect(find.text('任务趋势'), findsOneWidget);
      await tester.ensureVisible(find.text('任务趋势'));
      await tester.pumpAndSettle();
      await tester.drag(find.text('任务趋势'), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(find.text('四象限分布'), findsOneWidget);
      expect(find.text('重置'), findsOneWidget);

      await tester.tap(find.text('打卡统计'));
      await tester.pumpAndSettle();
      expect(find.text('本周报告'), findsOneWidget);
      expect(find.textContaining('已达标 1 / 1'), findsOneWidget);
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('提醒设置'), findsOneWidget);
      expect(find.text('隐私与权限'), findsOneWidget);
      expect(find.text('数据管理'), findsNothing);

      await tester.tap(find.text('隐私与权限'));
      await tester.pumpAndSettle();
      expect(find.text('本地优先隐私承诺'), findsOneWidget);
      expect(find.textContaining('POST_NOTIFICATIONS'), findsNothing);
      expect(find.text('M0 开发者技术诊断台'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    },
  );
}
