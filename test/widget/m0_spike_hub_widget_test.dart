import 'dart:io';
import 'package:tasklens/features/tasks/task_detail_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/app/app.dart';
import 'package:tasklens/app/router.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/domain/services/ocr_engine.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';

class _FakeReminderGateway implements ReminderGateway {
  _FakeReminderGateway(this.canonicalPath);

  final String canonicalPath;
  final List<ReminderSchedule> upserted = [];
  final List<int> cancelled = [];
  int openAppSettingsCalls = 0;
  int permissionStateCalls = 0;
  NotificationPermissionRequestResult nextPermissionRequestResult =
      const NotificationPermissionRequestResult(
        outcome: NotificationPermissionOutcome.granted,
        granted: true,
        notificationsEnabled: true,
        openedSettings: false,
      );
  ReminderPermissionState currentPermissionState =
      const ReminderPermissionState(
        notificationsEnabled: true,
        postNotificationsGranted: true,
        exactAlarmAllowed: false,
        channelId: 'task_deadline_reminders',
        channelExists: true,
        channelImportance: 4,
        channelHasSound: true,
        channelVibrationEnabled: true,
        sdkInt: 36,
      );
  void Function(String taskId)? deepLinkHandler;

  @override
  Future<void> cancel(int platformNotificationId) async {
    cancelled.add(platformNotificationId);
  }

  @override
  Future<String?> consumeInitialDeepLinkTaskId() async => null;

  @override
  Future<String> getDatabaseCanonicalPath() async => canonicalPath;

  @override
  Future<ReminderPermissionState> getPermissionState() async {
    permissionStateCalls++;
    return currentPermissionState;
  }

  @override
  Future<bool> openAppNotificationSettings() async {
    openAppSettingsCalls++;
    return true;
  }

  @override
  Future<void> openNotificationChannelSettings() async {}

  @override
  Future<NativeProjectionReadSnapshot> readProjectionForSpike(
    int platformNotificationId,
  ) async {
    return NativeProjectionReadSnapshot(
      status: 'found',
      platformNotificationId: platformNotificationId,
      taskId: upserted.isNotEmpty ? upserted.last.taskId : 'mock-task',
      scheduleRevision: 1,
      triggerAtUtcMs: 999999999,
      active: true,
      isCompleted: false,
      projectionVersion: 1,
    );
  }

  @override
  Future<ReconcileResult> reconcile() async {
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
    return nextPermissionRequestResult;
  }

  @override
  void setDeepLinkHandler(void Function(String taskId)? handler) {
    deepLinkHandler = handler;
  }

  @override
  Future<ScheduleResult> upsert(ReminderSchedule schedule) async {
    upserted.add(schedule);
    return const ScheduleResult(
      status: ScheduleStatus.inexactScheduled,
      reason: 'exact_alarm_not_granted_degraded_to_inexact',
    );
  }
}

class _FakeOcrEngine implements OcrEngine {
  @override
  Future<void> dispose() async {}

  @override
  Future<List<OcrStageDiagnostic>> diagnoseStages(File imageFile) async {
    return const [
      OcrStageDiagnostic(
        stage: 'image_load',
        passed: true,
        durationMs: 2,
        summary: 'bytes=100',
      ),
    ];
  }

  @override
  Future<OcrDocument> recognize(File imageFile) async {
    return const OcrDocument(
      fullText: '高等数学第七章作业 截止时间 2026-12-05 23:59',
      blocks: [],
      durationMs: 18,
      engineId: 'fake_ocr',
    );
  }
}

void main() {
  testWidgets(
    'M0SpikeHubPage verifies path match and schedules degraded test alarm',
    (tester) async {
      const fakePath =
          '/data/user/0/com.tasklens.app/databases/tasklens.sqlite';
      final db = AppDatabase(NativeDatabase.memory());
      final gateway = _FakeReminderGateway(fakePath);
      final logger = SanitizedLogger();

      addTearDown(() async {
        await db.close();
      });

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            sanitizedLoggerProvider.overrideWithValue(logger),
            appDatabaseProvider.overrideWithValue(db),
            databaseCanonicalPathProvider.overrideWithValue(fakePath),
            reminderGatewayProvider.overrideWithValue(gateway),
            ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
            initialDeepLinkTaskIdProvider.overrideWithValue(null),
            initialRouteOverrideProvider.overrideWithValue('/m0-spike'),
          ],
          child: const TaskLensApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('TaskLens M0 技术 Spike 验证台'), findsOneWidget);
      expect(find.text('路径完全一致: PASS'), findsOneWidget);

      final scheduleBtn = find.text('调度 10s 测试提醒');
      await tester.scrollUntilVisible(
        scheduleBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(scheduleBtn);
      await tester.pumpAndSettle();
      await tester.tap(scheduleBtn);
      await tester.pumpAndSettle();

      expect(gateway.upserted.length, 1);
      expect(find.textContaining('inexactScheduled'), findsOneWidget);

      final completeBtn = find.text('完成任务并取消');
      await tester.ensureVisible(completeBtn);
      await tester.pumpAndSettle();
      await tester.tap(completeBtn);
      await tester.pumpAndSettle();
      expect(gateway.cancelled, [1]);
      expect(find.text('当前无活动测试任务（请先点击「调度 10s 测试提醒」）'), findsOneWidget);
    },
  );

  testWidgets(
    'Shows explicit prompt when task buttons tapped without active task and refreshes permissions on resume',
    (tester) async {
      const fakePath =
          '/data/user/0/com.tasklens.app/databases/tasklens.sqlite';
      final db = AppDatabase(NativeDatabase.memory());
      final gateway = _FakeReminderGateway(fakePath);
      gateway.nextPermissionRequestResult =
          const NotificationPermissionRequestResult(
            outcome: NotificationPermissionOutcome.openedSettings,
            granted: false,
            notificationsEnabled: false,
            openedSettings: true,
          );
      final logger = SanitizedLogger();

      addTearDown(() async {
        await db.close();
      });

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            sanitizedLoggerProvider.overrideWithValue(logger),
            appDatabaseProvider.overrideWithValue(db),
            databaseCanonicalPathProvider.overrideWithValue(fakePath),
            reminderGatewayProvider.overrideWithValue(gateway),
            ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
            initialDeepLinkTaskIdProvider.overrideWithValue(null),
            initialRouteOverrideProvider.overrideWithValue('/m0-spike'),
          ],
          child: const TaskLensApp(),
        ),
      );

      await tester.pumpAndSettle();

      // 未调度任务时不应凭空制造虚假任务
      expect(await db.loadLatestActiveSpikeTask(), isNull);

      final deleteBtn = find.text('硬删除任务');
      await tester.scrollUntilVisible(
        deleteBtn,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(deleteBtn);
      await tester.pumpAndSettle();

      expect(find.text('当前无活动测试任务（请先点击「调度 10s 测试提醒」）'), findsOneWidget);

      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      expect(find.text('当前无活动测试任务，请先点击「调度 10s 测试提醒」'), findsWidgets);

      final reqPermBtn = find.text('申请通知权限');
      await tester.ensureVisible(reqPermBtn);
      await tester.pumpAndSettle();
      await tester.tap(reqPermBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('已跳转系统应用通知设置页'), findsWidgets);

      final callsBeforeResume = gateway.permissionStateCalls;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(gateway.permissionStateCalls, greaterThan(callsBeforeResume));
    },
  );

  testWidgets(
    'DeepLink initial taskId routes to TaskDetailPage and disposes cleanly',
    (tester) async {
      const fakePath =
          '/data/user/0/com.tasklens.app/databases/tasklens.sqlite';
      final db = AppDatabase(NativeDatabase.memory());
      final gateway = _FakeReminderGateway(fakePath);

      addTearDown(() async {
        await db.close();
      });

      await tester.pumpWidget(
        ProviderScope(
          retry: (retryCount, error) => null,
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            databaseCanonicalPathProvider.overrideWithValue(fakePath),
            reminderGatewayProvider.overrideWithValue(gateway),
            ocrEngineProvider.overrideWithValue(_FakeOcrEngine()),
            initialDeepLinkTaskIdProvider.overrideWithValue('task-deep-999'),
            tasksStreamProvider.overrideWith((ref) => Stream.value(const [])),
          ],
          child: const TaskLensApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(gateway.deepLinkHandler, isNotNull);
      expect(find.text('任务详情'), findsOneWidget);
      expect(
        tester.widget<TaskDetailPage>(find.byType(TaskDetailPage)).taskId,
        'task-deep-999',
      );
      expect(find.text('任务不存在或已被删除'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(gateway.deepLinkHandler, isNull);
    },
  );
}
