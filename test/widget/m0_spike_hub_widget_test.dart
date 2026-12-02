import 'dart:io';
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
    return const ReminderPermissionState(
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
  Future<bool> requestNotificationPermission() async => true;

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
    },
  );

  testWidgets(
    'DeepLink initial taskId routes to DeepLinkTaskPage and disposes cleanly',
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
          ],
          child: const TaskLensApp(),
        ),
      );

      await tester.pumpAndSettle();

      expect(gateway.deepLinkHandler, isNotNull);
      expect(find.text('M0 通知深链验证'), findsOneWidget);
      expect(find.text('传递的 taskId: task-deep-999'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(gateway.deepLinkHandler, isNull);
    },
  );
}
