import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'creates task with multi-node reminders, updates quadrant, completes, and prunes orphan assets',
    () async {
      await db.upsertSourceAsset(
        id: 'asset-1',
        privatePath: 'source_assets/a1.jpg',
        sourceType: 'gallery',
        originalSha256: 'abc123',
        mimeType: 'image/jpeg',
        fileSizeBytes: 1024,
      );

      final nowUtc = DateTime.now().toUtc();
      final deadlineMs = nowUtc
          .add(const Duration(days: 3))
          .millisecondsSinceEpoch;
      final startMs = nowUtc.millisecondsSinceEpoch;

      final scheduledIds = await db.createTask(
        taskId: 'task-1',
        title: '数电实验报告',
        startAtUtcMs: startMs,
        startZoneId: 'Asia/Shanghai',
        startTimeOrigin: 'user',
        deadlineAtUtcMs: deadlineMs,
        deadlineZoneId: 'Asia/Shanghai',
        quadrant: null,
        reminderOffsetsMinutes: const [1440, 60, 30],
        remindersEnabled: true,
        sourceAssetId: 'asset-1',
      );

      expect(scheduledIds.length, 3);

      final loaded = await db.getTaskById('task-1');
      expect(loaded, isNotNull);
      expect(loaded!.quadrant, isNull);
      expect(loaded.reminders.length, 3);
      expect(loaded.sources.length, 1);

      await db.updateTaskQuadrant('task-1', TaskQuadrant.q1);
      final updated = await db.getTaskById('task-1');
      expect(updated!.quadrant, TaskQuadrant.q1);

      final cancelled = await db.setTaskCompleted('task-1', completed: true);
      expect(cancelled.length, 3);

      final deleted = await db.deleteTaskAndUnreferencedAssets('task-1');
      expect(deleted.cancelledNotificationIds.length, 3);
      expect(deleted.orphanAssetRelativePaths, ['source_assets/a1.jpg']);
    },
  );

  test(
    'computeStats keeps onTimeRatePercent <= 100 even with early completions',
    () async {
      final nowUtc = DateTime(2026, 12, 10, 12, 0).toUtc();

      // Task 1: future deadline, already completed early
      await db.createTask(
        taskId: 't-early',
        title: '提前完成任务',
        startAtUtcMs: nowUtc
            .subtract(const Duration(days: 2))
            .millisecondsSinceEpoch,
        startZoneId: 'UTC',
        startTimeOrigin: 'user',
        deadlineAtUtcMs: nowUtc
            .add(const Duration(days: 2))
            .millisecondsSinceEpoch,
        deadlineZoneId: 'UTC',
        reminderOffsetsMinutes: const [],
        remindersEnabled: false,
      );
      await db.setTaskCompleted('t-early', completed: true);

      // Task 2: past deadline, not completed (overdue)
      await db.createTask(
        taskId: 't-overdue',
        title: '已逾期任务',
        startAtUtcMs: nowUtc
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
        startZoneId: 'UTC',
        startTimeOrigin: 'user',
        deadlineAtUtcMs: nowUtc
            .subtract(const Duration(hours: 2))
            .millisecondsSinceEpoch,
        deadlineZoneId: 'UTC',
        reminderOffsetsMinutes: const [],
        remindersEnabled: false,
      );

      final all = await db.getAllTasks();
      final stats = AppDatabase.computeStats(all, nowUtc: nowUtc);

      expect(stats.totalCount, 2);
      expect(stats.completedCount, 1);
      expect(stats.overdueCount, 1);
      expect(stats.duePassedTotalCount, 1);
      expect(stats.onTimeCompletedDuePassedCount, 0);
      expect(stats.onTimeRatePercent, 0.0);
    },
  );
}
