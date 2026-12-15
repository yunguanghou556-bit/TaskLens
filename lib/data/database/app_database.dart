import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:tasklens/data/database/tables.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/domain/services/reminder_planner.dart';

part 'app_database.g.dart';

class TaskDeleteResult {
  const TaskDeleteResult({
    required this.cancelledNotificationIds,
    required this.orphanAssetRelativePaths,
  });

  final List<int> cancelledNotificationIds;
  final List<String> orphanAssetRelativePaths;
}

class SqliteDiagnostics {
  const SqliteDiagnostics({
    required this.journalMode,
    required this.foreignKeysEnabled,
    required this.busyTimeoutMs,
    required this.sqliteVersion,
  });

  final String journalMode;
  final bool foreignKeysEnabled;
  final int busyTimeoutMs;
  final String sqliteVersion;
}

class SpikeTaskScheduleRecord {
  const SpikeTaskScheduleRecord({
    required this.taskId,
    required this.platformNotificationId,
    required this.scheduleRevision,
    required this.triggerAtUtcMs,
    required this.deadlineAtUtcMs,
    required this.isCompleted,
  });

  final String taskId;
  final int platformNotificationId;
  final int scheduleRevision;
  final int triggerAtUtcMs;
  final int deadlineAtUtcMs;
  final bool isCompleted;
}

@DriftDatabase(
  tables: [
    Tasks,
    SourceAssets,
    TaskSources,
    Reminders,
    NativeReminderProjection,
    ScheduleOutbox,
    AppSettings,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  factory AppDatabase.openAtPath(String canonicalPath) {
    return AppDatabase(
      driftDatabase(
        name: 'tasklens',
        native: DriftNativeOptions(databasePath: () async => canonicalPath),
      ),
    );
  }

  static const int maxPlatformNotificationId = 2147483647;
  static const String _nextPlatformIdKey = 'next_platform_notification_id';
  static const String _reminderPrefsKey = 'reminder_preferences_v1';
  static const String _statsResetAtKey = 'stats_reset_at_utc_ms_v1';
  static const String _habitsBookKey = 'habits.v1';
  static const int currentProjectionVersion = 1;

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA busy_timeout = 3000');
    },
  );

  Future<SqliteDiagnostics> readSqliteDiagnostics() async {
    final journalRow = await customSelect(
      'PRAGMA journal_mode',
    ).getSingleOrNull();
    final fkRow = await customSelect('PRAGMA foreign_keys').getSingleOrNull();
    final busyRow = await customSelect('PRAGMA busy_timeout').getSingleOrNull();
    final versionRow = await customSelect(
      'SELECT sqlite_version() AS v',
    ).getSingleOrNull();

    final journalMode = journalRow?.data.values.first?.toString() ?? 'unknown';
    final fkRaw = fkRow?.data.values.first;
    final foreignKeysEnabled = fkRaw == 1 || fkRaw == true;
    final busyRaw = busyRow?.data.values.first;
    final busyTimeoutMs = busyRaw is int ? busyRaw : 0;
    final sqliteVersion = versionRow?.read<String>('v') ?? 'unknown';

    return SqliteDiagnostics(
      journalMode: journalMode,
      foreignKeysEnabled: foreignKeysEnabled,
      busyTimeoutMs: busyTimeoutMs,
      sqliteVersion: sqliteVersion,
    );
  }

  /// 受控递增分配 1..2_147_483_647 范围内的正 int32 平台通知 ID。
  Future<int> allocateNextPlatformNotificationId() async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final existing = await (select(
      appSettings,
    )..where((t) => t.key.equals(_nextPlatformIdKey))).getSingleOrNull();

    final nextId = existing == null ? 1 : int.parse(existing.value);
    if (nextId < 1 || nextId > maxPlatformNotificationId) {
      throw StateError(
        'platform_notification_id_exhausted: $nextId > $maxPlatformNotificationId',
      );
    }

    final followingId = nextId + 1;
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: _nextPlatformIdKey,
        value: followingId.toString(),
        updatedAtUtcMs: nowMs,
      ),
    );
    return nextId;
  }

  /// M0 Spike：在一个 SQLite 事务内写入测试 Task、Reminder、NativeReminderProjection 和 ScheduleOutbox。
  Future<SpikeTaskScheduleRecord> createSpikeTaskWithReminder({
    required String taskId,
    required String title,
    required int triggerAtUtcMs,
    required int deadlineAtUtcMs,
    required String zoneId,
  }) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final notificationId = await allocateNextPlatformNotificationId();
      const initialRevision = 1;

      await into(tasks).insert(
        TasksCompanion.insert(
          id: taskId,
          title: title,
          startAtUtcMs: nowMs,
          startZoneId: zoneId,
          startTimeOrigin: 'default_now',
          deadlineAtUtcMs: deadlineAtUtcMs,
          deadlineZoneId: zoneId,
          createdAtUtcMs: nowMs,
          updatedAtUtcMs: nowMs,
        ),
      );

      await into(reminders).insert(
        RemindersCompanion.insert(
          taskId: taskId,
          platformNotificationId: notificationId,
          offsetMinutes: 0,
          triggerAtUtcMs: triggerAtUtcMs,
          scheduleRevision: initialRevision,
        ),
      );

      await into(nativeReminderProjection).insert(
        NativeReminderProjectionCompanion.insert(
          platformNotificationId: Value(notificationId),
          taskId: taskId,
          scheduleRevision: initialRevision,
          triggerAtUtcMs: triggerAtUtcMs,
          active: const Value(true),
          isCompleted: const Value(false),
          titleSnapshot: title,
          bodySnapshot: 'M0 原生提醒校验：$title',
          projectionVersion: const Value(currentProjectionVersion),
        ),
      );

      await into(scheduleOutbox).insert(
        ScheduleOutboxCompanion.insert(
          commandKey: 'UPSERT:$notificationId:r$initialRevision',
          operation: 'UPSERT',
          platformNotificationId: notificationId,
          scheduleRevision: initialRevision,
          payloadJson: jsonEncode({
            'taskId': taskId,
            'triggerAtUtcMs': triggerAtUtcMs,
          }),
          createdAtUtcMs: nowMs,
          updatedAtUtcMs: nowMs,
        ),
      );

      return SpikeTaskScheduleRecord(
        taskId: taskId,
        platformNotificationId: notificationId,
        scheduleRevision: initialRevision,
        triggerAtUtcMs: triggerAtUtcMs,
        deadlineAtUtcMs: deadlineAtUtcMs,
        isCompleted: false,
      );
    });
  }

  /// M0 Spike：修改截止时间 / 触发时间并递增 scheduleRevision。
  Future<int> bumpSpikeScheduleRevision({
    required String taskId,
    required int platformNotificationId,
    required int newTriggerAtUtcMs,
    required int newDeadlineAtUtcMs,
  }) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final task = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingle();
      final nextRevision = task.scheduleRevision + 1;

      await (update(tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(
          deadlineAtUtcMs: Value(newDeadlineAtUtcMs),
          scheduleRevision: Value(nextRevision),
          updatedAtUtcMs: Value(nowMs),
        ),
      );

      await (update(reminders)..where(
            (r) => r.platformNotificationId.equals(platformNotificationId),
          ))
          .write(
            RemindersCompanion(
              triggerAtUtcMs: Value(newTriggerAtUtcMs),
              scheduleRevision: Value(nextRevision),
            ),
          );

      await (update(nativeReminderProjection)..where(
            (p) => p.platformNotificationId.equals(platformNotificationId),
          ))
          .write(
            NativeReminderProjectionCompanion(
              scheduleRevision: Value(nextRevision),
              triggerAtUtcMs: Value(newTriggerAtUtcMs),
              active: const Value(true),
            ),
          );

      await into(scheduleOutbox).insert(
        ScheduleOutboxCompanion.insert(
          commandKey: 'UPSERT:$platformNotificationId:r$nextRevision',
          operation: 'UPSERT',
          platformNotificationId: platformNotificationId,
          scheduleRevision: nextRevision,
          payloadJson: jsonEncode({
            'taskId': taskId,
            'triggerAtUtcMs': newTriggerAtUtcMs,
          }),
          createdAtUtcMs: nowMs,
          updatedAtUtcMs: nowMs,
        ),
      );

      return nextRevision;
    });
  }

  /// M0 Spike：仅恢复已存在的未完成 M0 测试任务，绝不自动制造虚假任务。
  Future<SpikeTaskScheduleRecord?> loadLatestActiveSpikeTask() async {
    final latestTask =
        await (select(tasks)
              ..where((t) => t.isCompleted.equals(false) & t.title.like('M0 %'))
              ..orderBy([(t) => OrderingTerm.desc(t.createdAtUtcMs)])
              ..limit(1))
            .getSingleOrNull();
    if (latestTask == null) {
      return null;
    }

    final reminder =
        await (select(reminders)
              ..where((r) => r.taskId.equals(latestTask.id))
              ..orderBy([(r) => OrderingTerm.desc(r.id)])
              ..limit(1))
            .getSingleOrNull();
    if (reminder == null) {
      return null;
    }

    return SpikeTaskScheduleRecord(
      taskId: latestTask.id,
      platformNotificationId: reminder.platformNotificationId,
      scheduleRevision: latestTask.scheduleRevision,
      triggerAtUtcMs: reminder.triggerAtUtcMs,
      deadlineAtUtcMs: latestTask.deadlineAtUtcMs,
      isCompleted: latestTask.isCompleted,
    );
  }

  /// M0 Spike：标记任务完成、禁用关联提醒、将投影置为无效并写入 CANCEL Outbox。
  Future<List<int>> markSpikeTaskCompleted(String taskId) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final task = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (task == null) {
        return const <int>[];
      }
      final nextRevision = task.scheduleRevision + 1;

      final taskReminders = await (select(
        reminders,
      )..where((r) => r.taskId.equals(taskId))).get();
      final projections = await (select(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).get();

      final ids = <int>{
        ...taskReminders.map((r) => r.platformNotificationId),
        ...projections.map((p) => p.platformNotificationId),
      }.toList();

      await (update(tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(
          isCompleted: const Value(true),
          completedAtUtcMs: Value(nowMs),
          scheduleRevision: Value(nextRevision),
          updatedAtUtcMs: Value(nowMs),
        ),
      );

      await (update(reminders)..where((r) => r.taskId.equals(taskId))).write(
        RemindersCompanion(
          enabled: const Value(false),
          scheduleRevision: Value(nextRevision),
        ),
      );

      await (update(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).write(
        NativeReminderProjectionCompanion(
          active: const Value(false),
          isCompleted: const Value(true),
          scheduleRevision: Value(nextRevision),
        ),
      );

      for (final id in ids) {
        await into(scheduleOutbox).insertOnConflictUpdate(
          ScheduleOutboxCompanion.insert(
            commandKey: 'CANCEL:$id:r$nextRevision',
            operation: 'CANCEL',
            platformNotificationId: id,
            scheduleRevision: nextRevision,
            payloadJson: jsonEncode({'taskId': taskId}),
            createdAtUtcMs: nowMs,
            updatedAtUtcMs: nowMs,
          ),
        );
      }

      return ids;
    });
  }

  /// M0 Spike：按硬删除规范先使投影失效，再写入 CANCEL Outbox，随后清理提醒、投影与任务。
  Future<List<int>> deleteSpikeTask(String taskId) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final task = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (task == null) {
        return const <int>[];
      }

      final taskReminders = await (select(
        reminders,
      )..where((r) => r.taskId.equals(taskId))).get();
      final projections = await (select(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).get();
      final ids = <int>{
        ...taskReminders.map((r) => r.platformNotificationId),
        ...projections.map((p) => p.platformNotificationId),
      }.toList();

      await (update(nativeReminderProjection)
            ..where((p) => p.taskId.equals(taskId)))
          .write(const NativeReminderProjectionCompanion(active: Value(false)));

      for (final id in ids) {
        await into(scheduleOutbox).insertOnConflictUpdate(
          ScheduleOutboxCompanion.insert(
            commandKey: 'CANCEL:$id:r${task.scheduleRevision + 1}',
            operation: 'CANCEL',
            platformNotificationId: id,
            scheduleRevision: task.scheduleRevision + 1,
            payloadJson: jsonEncode({'taskId': taskId}),
            createdAtUtcMs: nowMs,
            updatedAtUtcMs: nowMs,
          ),
        );
      }

      await (delete(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).go();
      await (delete(reminders)..where((r) => r.taskId.equals(taskId))).go();
      await (delete(tasks)..where((t) => t.id.equals(taskId))).go();
      return ids;
    });
  }

  // ==================== M1 正式业务 DAO 方法 ====================

  Stream<List<int>> watchQuadrantCounts() =>
      customSelect(
        'SELECT tasklens_counts(quadrant) AS totals FROM tasks WHERE is_completed = 0',
        readsFrom: {tasks},
      ).watchSingle().map(
        (row) => (jsonDecode(row.read<String>('totals')) as List<dynamic>)
            .cast<int>(),
      );

  Stream<List<TaskRow>> watchUnclassified() =>
      (select(tasks)
            ..where(
              (t) =>
                  t.isCompleted.equals(false) &
                  (t.quadrant.isNull() |
                      t.quadrant.isNotIn(
                        TaskQuadrant.values.map((q) => q.code),
                      )),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.deadlineAtUtcMs)]))
          .watch();

  Stream<List<TaskItem>> watchAllTasks() {
    return customSelect(
      'SELECT 1',
      readsFrom: {tasks, reminders, taskSources, sourceAssets},
    ).watch().asyncMap((_) => getAllTasks());
  }

  Future<List<TaskItem>> getAllTasks() async {
    final taskRows =
        await (select(tasks)..orderBy([
              (t) => OrderingTerm.asc(t.isCompleted),
              (t) => OrderingTerm.asc(t.deadlineAtUtcMs),
            ]))
            .get();
    if (taskRows.isEmpty) return const [];

    final reminderRows = await (select(
      reminders,
    )..orderBy([(r) => OrderingTerm.asc(r.triggerAtUtcMs)])).get();
    final sourceLinkRows = await select(taskSources).get();
    final assetRows = await select(sourceAssets).get();

    final assetById = {for (final a in assetRows) a.id: a};
    final remindersByTask = <String, List<ReminderRow>>{};
    for (final r in reminderRows) {
      remindersByTask.putIfAbsent(r.taskId, () => []).add(r);
    }

    final sourcesByTask = <String, List<TaskSourceLink>>{};
    for (final link in sourceLinkRows) {
      final asset = assetById[link.sourceAssetId];
      if (asset != null) {
        sourcesByTask
            .putIfAbsent(link.taskId, () => [])
            .add(TaskSourceLink(asset: asset, evidenceText: link.evidenceText));
      }
    }

    return taskRows
        .map(
          (row) => TaskItem(
            row: row,
            reminders: remindersByTask[row.id] ?? const [],
            sources: sourcesByTask[row.id] ?? const [],
          ),
        )
        .toList(growable: false);
  }

  Future<TaskItem?> getTaskById(String taskId) async {
    final row = await (select(
      tasks,
    )..where((t) => t.id.equals(taskId))).getSingleOrNull();
    if (row == null) return null;

    final taskReminders =
        await (select(reminders)
              ..where((r) => r.taskId.equals(taskId))
              ..orderBy([(r) => OrderingTerm.asc(r.triggerAtUtcMs)]))
            .get();
    final links = await (select(
      taskSources,
    )..where((s) => s.taskId.equals(taskId))).get();

    final sourceLinks = <TaskSourceLink>[];
    for (final link in links) {
      final asset = await (select(
        sourceAssets,
      )..where((a) => a.id.equals(link.sourceAssetId))).getSingleOrNull();
      if (asset != null) {
        sourceLinks.add(
          TaskSourceLink(asset: asset, evidenceText: link.evidenceText),
        );
      }
    }

    return TaskItem(row: row, reminders: taskReminders, sources: sourceLinks);
  }

  Future<void> upsertSourceAsset({
    required String id,
    required String privatePath,
    required String sourceType,
    required String originalSha256,
    required String mimeType,
    required int fileSizeBytes,
    int? width,
    int? height,
  }) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await into(sourceAssets).insertOnConflictUpdate(
      SourceAssetsCompanion.insert(
        id: id,
        privatePath: privatePath,
        sourceType: sourceType,
        originalSha256: originalSha256,
        mimeType: mimeType,
        width: Value(width),
        height: Value(height),
        fileSizeBytes: fileSizeBytes,
        createdAtUtcMs: nowMs,
      ),
    );
  }

  Future<List<SourceAssetRow>> getAllSourceAssets({int? limit}) async {
    final query = select(sourceAssets)
      ..orderBy([(a) => OrderingTerm.desc(a.createdAtUtcMs)]);
    if (limit != null) {
      query.limit(limit);
    }
    return query.get();
  }

  Future<Set<String>> getReferencedSourceAssetIds() async {
    final links = await select(taskSources).get();
    return links.map((l) => l.sourceAssetId).toSet();
  }

  Future<List<String>> pruneOrphanSourceAssets() {
    return transaction(() async {
      final links = await select(taskSources).get();
      final referenced = links.map((l) => l.sourceAssetId).toSet();
      final allAssets = await select(sourceAssets).get();
      final deletedPaths = <String>[];
      for (final asset in allAssets) {
        if (!referenced.contains(asset.id)) {
          await (delete(
            sourceAssets,
          )..where((a) => a.id.equals(asset.id))).go();
          deletedPaths.add(asset.privatePath);
        }
      }
      return deletedPaths;
    });
  }

  Future<List<int>> createTask({
    required String taskId,
    required String title,
    String? courseName,
    String? description,
    required int startAtUtcMs,
    required String startZoneId,
    required String startTimeOrigin,
    required int deadlineAtUtcMs,
    required String deadlineZoneId,
    String? deadlineOriginalText,
    TaskQuadrant? quadrant,
    List<int> reminderOffsetsMinutes = const [],
    List<int>? reminderOffsetsSeconds,
    required bool remindersEnabled,
    String? sourceAssetId,
    String? evidenceText,
  }) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      const initialRevision = 1;

      await into(tasks).insert(
        TasksCompanion.insert(
          id: taskId,
          title: title.trim(),
          courseName: Value(
            courseName?.trim().isEmpty == true ? null : courseName?.trim(),
          ),
          description: Value(
            description?.trim().isEmpty == true ? null : description?.trim(),
          ),
          startAtUtcMs: startAtUtcMs,
          startZoneId: startZoneId,
          startTimeOrigin: startTimeOrigin,
          deadlineAtUtcMs: deadlineAtUtcMs,
          deadlineZoneId: deadlineZoneId,
          deadlineOriginalText: Value(deadlineOriginalText),
          quadrant: Value(quadrant?.code),
          createdAtUtcMs: nowMs,
          updatedAtUtcMs: nowMs,
        ),
      );

      if (sourceAssetId != null) {
        await into(taskSources).insertOnConflictUpdate(
          TaskSourcesCompanion.insert(
            taskId: taskId,
            sourceAssetId: sourceAssetId,
            evidenceText: Value(evidenceText),
          ),
        );
      }

      if (!remindersEnabled) return const <int>[];

      final planned = ReminderPlanner.planForDeadlineSeconds(
        deadlineAtUtcMs: deadlineAtUtcMs,
        offsetSecondsList:
            reminderOffsetsSeconds ??
            reminderOffsetsMinutes.map((m) => m * 60).toList(),
        nowUtcMs: nowMs,
      );

      final scheduledIds = <int>[];
      for (final node in planned) {
        final notifId = await allocateNextPlatformNotificationId();
        scheduledIds.add(notifId);
        await into(reminders).insert(
          RemindersCompanion.insert(
            taskId: taskId,
            platformNotificationId: notifId,
            offsetMinutes: node.offsetMinutes,
            triggerAtUtcMs: node.triggerAtUtcMs,
            scheduleRevision: initialRevision,
          ),
        );
        await into(nativeReminderProjection).insert(
          NativeReminderProjectionCompanion.insert(
            platformNotificationId: Value(notifId),
            taskId: taskId,
            scheduleRevision: initialRevision,
            triggerAtUtcMs: node.triggerAtUtcMs,
            active: const Value(true),
            isCompleted: const Value(false),
            titleSnapshot: title.trim(),
            bodySnapshot: ReminderPlanner.formatOffsetSecondsBody(
              node.offsetSeconds,
            ),
            projectionVersion: const Value(currentProjectionVersion),
          ),
        );
        await into(scheduleOutbox).insert(
          ScheduleOutboxCompanion.insert(
            commandKey: 'UPSERT:$notifId:r$initialRevision',
            operation: 'UPSERT',
            platformNotificationId: notifId,
            scheduleRevision: initialRevision,
            payloadJson: jsonEncode({
              'taskId': taskId,
              'triggerAtUtcMs': node.triggerAtUtcMs,
            }),
            createdAtUtcMs: nowMs,
            updatedAtUtcMs: nowMs,
          ),
        );
      }
      return scheduledIds;
    });
  }

  Future<List<int>> updateTask({
    required String taskId,
    required String title,
    String? courseName,
    String? description,
    required int startAtUtcMs,
    required String startZoneId,
    required String startTimeOrigin,
    required int deadlineAtUtcMs,
    required String deadlineZoneId,
    TaskQuadrant? quadrant,
    List<int> reminderOffsetsMinutes = const [],
    List<int>? reminderOffsetsSeconds,
    required bool remindersEnabled,
  }) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final existing = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingle();
      final nextRevision = existing.scheduleRevision + 1;

      final oldReminders = await (select(
        reminders,
      )..where((r) => r.taskId.equals(taskId))).get();
      final oldProjections = await (select(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).get();

      final cancelledIds = <int>{
        ...oldReminders.map((r) => r.platformNotificationId),
        ...oldProjections.map((p) => p.platformNotificationId),
      }.toList();

      for (final oldId in cancelledIds) {
        await into(scheduleOutbox).insertOnConflictUpdate(
          ScheduleOutboxCompanion.insert(
            commandKey: 'CANCEL:$oldId:r$nextRevision',
            operation: 'CANCEL',
            platformNotificationId: oldId,
            scheduleRevision: nextRevision,
            payloadJson: jsonEncode({'taskId': taskId}),
            createdAtUtcMs: nowMs,
            updatedAtUtcMs: nowMs,
          ),
        );
      }

      await (delete(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).go();
      await (delete(reminders)..where((r) => r.taskId.equals(taskId))).go();

      await (update(tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(
          title: Value(title.trim()),
          courseName: Value(
            courseName?.trim().isEmpty == true ? null : courseName?.trim(),
          ),
          description: Value(
            description?.trim().isEmpty == true ? null : description?.trim(),
          ),
          startAtUtcMs: Value(startAtUtcMs),
          startZoneId: Value(startZoneId),
          startTimeOrigin: Value(startTimeOrigin),
          deadlineAtUtcMs: Value(deadlineAtUtcMs),
          deadlineZoneId: Value(deadlineZoneId),
          quadrant: Value(quadrant?.code),
          scheduleRevision: Value(nextRevision),
          updatedAtUtcMs: Value(nowMs),
        ),
      );

      if (!existing.isCompleted && remindersEnabled) {
        final planned = ReminderPlanner.planForDeadlineSeconds(
          deadlineAtUtcMs: deadlineAtUtcMs,
          offsetSecondsList:
              reminderOffsetsSeconds ??
              reminderOffsetsMinutes.map((m) => m * 60).toList(),
          nowUtcMs: nowMs,
        );
        for (final node in planned) {
          final notifId = await allocateNextPlatformNotificationId();
          await into(reminders).insert(
            RemindersCompanion.insert(
              taskId: taskId,
              platformNotificationId: notifId,
              offsetMinutes: node.offsetMinutes,
              triggerAtUtcMs: node.triggerAtUtcMs,
              scheduleRevision: nextRevision,
            ),
          );
          await into(nativeReminderProjection).insert(
            NativeReminderProjectionCompanion.insert(
              platformNotificationId: Value(notifId),
              taskId: taskId,
              scheduleRevision: nextRevision,
              triggerAtUtcMs: node.triggerAtUtcMs,
              active: const Value(true),
              isCompleted: const Value(false),
              titleSnapshot: title.trim(),
              bodySnapshot: ReminderPlanner.formatOffsetSecondsBody(
                node.offsetSeconds,
              ),
              projectionVersion: const Value(currentProjectionVersion),
            ),
          );
          await into(scheduleOutbox).insert(
            ScheduleOutboxCompanion.insert(
              commandKey: 'UPSERT:$notifId:r$nextRevision',
              operation: 'UPSERT',
              platformNotificationId: notifId,
              scheduleRevision: nextRevision,
              payloadJson: jsonEncode({
                'taskId': taskId,
                'triggerAtUtcMs': node.triggerAtUtcMs,
              }),
              createdAtUtcMs: nowMs,
              updatedAtUtcMs: nowMs,
            ),
          );
        }
      }

      return cancelledIds;
    });
  }

  Future<void> updateTaskQuadrant(String taskId, TaskQuadrant? quadrant) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await (update(tasks)..where((t) => t.id.equals(taskId))).write(
      TasksCompanion(
        quadrant: Value(quadrant?.code),
        updatedAtUtcMs: Value(nowMs),
      ),
    );
  }

  Future<List<int>> setTaskCompleted(String taskId, {required bool completed}) {
    if (completed) {
      return markSpikeTaskCompleted(taskId);
    }
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final task = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (task == null) return const <int>[];
      final nextRevision = task.scheduleRevision + 1;

      await (update(tasks)..where((t) => t.id.equals(taskId))).write(
        TasksCompanion(
          isCompleted: const Value(false),
          completedAtUtcMs: const Value(null),
          scheduleRevision: Value(nextRevision),
          updatedAtUtcMs: Value(nowMs),
        ),
      );

      final taskReminders = await (select(
        reminders,
      )..where((r) => r.taskId.equals(taskId))).get();
      for (final rem in taskReminders) {
        final isFuture = rem.triggerAtUtcMs > nowMs;
        await (update(reminders)..where((r) => r.id.equals(rem.id))).write(
          RemindersCompanion(
            enabled: Value(isFuture),
            scheduleRevision: Value(nextRevision),
          ),
        );
        await (update(nativeReminderProjection)..where(
              (p) =>
                  p.platformNotificationId.equals(rem.platformNotificationId),
            ))
            .write(
              NativeReminderProjectionCompanion(
                active: Value(isFuture),
                isCompleted: const Value(false),
                scheduleRevision: Value(nextRevision),
              ),
            );
        if (isFuture) {
          await into(scheduleOutbox).insertOnConflictUpdate(
            ScheduleOutboxCompanion.insert(
              commandKey: 'UPSERT:${rem.platformNotificationId}:r$nextRevision',
              operation: 'UPSERT',
              platformNotificationId: rem.platformNotificationId,
              scheduleRevision: nextRevision,
              payloadJson: jsonEncode({
                'taskId': taskId,
                'triggerAtUtcMs': rem.triggerAtUtcMs,
              }),
              createdAtUtcMs: nowMs,
              updatedAtUtcMs: nowMs,
            ),
          );
        }
      }
      return const <int>[];
    });
  }

  Future<TaskDeleteResult> deleteTaskAndUnreferencedAssets(String taskId) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final task = await (select(
        tasks,
      )..where((t) => t.id.equals(taskId))).getSingleOrNull();
      if (task == null) {
        return const TaskDeleteResult(
          cancelledNotificationIds: [],
          orphanAssetRelativePaths: [],
        );
      }

      final taskReminders = await (select(
        reminders,
      )..where((r) => r.taskId.equals(taskId))).get();
      final projections = await (select(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).get();
      final links = await (select(
        taskSources,
      )..where((l) => l.taskId.equals(taskId))).get();

      final ids = <int>{
        ...taskReminders.map((r) => r.platformNotificationId),
        ...projections.map((p) => p.platformNotificationId),
      }.toList();

      await (update(nativeReminderProjection)
            ..where((p) => p.taskId.equals(taskId)))
          .write(const NativeReminderProjectionCompanion(active: Value(false)));

      for (final id in ids) {
        await into(scheduleOutbox).insertOnConflictUpdate(
          ScheduleOutboxCompanion.insert(
            commandKey: 'CANCEL:$id:r${task.scheduleRevision + 1}',
            operation: 'CANCEL',
            platformNotificationId: id,
            scheduleRevision: task.scheduleRevision + 1,
            payloadJson: jsonEncode({'taskId': taskId}),
            createdAtUtcMs: nowMs,
            updatedAtUtcMs: nowMs,
          ),
        );
      }

      await (delete(taskSources)..where((l) => l.taskId.equals(taskId))).go();
      await (delete(
        nativeReminderProjection,
      )..where((p) => p.taskId.equals(taskId))).go();
      await (delete(reminders)..where((r) => r.taskId.equals(taskId))).go();
      await (delete(tasks)..where((t) => t.id.equals(taskId))).go();

      final orphanPaths = <String>[];
      for (final link in links) {
        final remaining = await (select(
          taskSources,
        )..where((l) => l.sourceAssetId.equals(link.sourceAssetId))).get();
        if (remaining.isEmpty) {
          final asset = await (select(
            sourceAssets,
          )..where((a) => a.id.equals(link.sourceAssetId))).getSingleOrNull();
          if (asset != null) {
            await (delete(
              sourceAssets,
            )..where((a) => a.id.equals(asset.id))).go();
            orphanPaths.add(asset.privatePath);
          }
        }
      }

      return TaskDeleteResult(
        cancelledNotificationIds: ids,
        orphanAssetRelativePaths: orphanPaths,
      );
    });
  }

  Future<ReminderPreferences> loadReminderPreferences() async {
    final row = await (select(
      appSettings,
    )..where((s) => s.key.equals(_reminderPrefsKey))).getSingleOrNull();
    if (row == null) return const ReminderPreferences();
    try {
      final decoded = jsonDecode(row.value) as Map<String, dynamic>;
      final rawSeconds = decoded['defaultOffsetsSeconds'] as List<dynamic>?;
      final rawMinutes = decoded['defaultOffsetsMinutes'] as List<dynamic>?;
      var offsetsSec = rawSeconds != null
          ? rawSeconds.map((e) => (e as num).toInt()).toList()
          : (rawMinutes?.map((e) => (e as num).toInt() * 60).toList() ??
                [...ReminderPlanner.defaultPresetOffsetsSeconds]);
      final migrated = decoded['migratedDeadlineNodeV2'] == true;
      if (!migrated && !offsetsSec.contains(0)) {
        offsetsSec = [...offsetsSec, 0]..sort((a, b) => b.compareTo(a));
      }
      final prefs = ReminderPreferences(
        remindersEnabled: decoded['remindersEnabled'] != false,
        defaultOffsetsSeconds: offsetsSec,
        vibrationEnabled: decoded['vibrationEnabled'] != false,
        urgentAlarmModeEnabled: decoded['urgentAlarmModeEnabled'] == true,
      );
      if (!migrated) {
        await saveReminderPreferences(prefs);
      }
      return prefs;
    } catch (_) {
      return const ReminderPreferences();
    }
  }

  Future<void> saveReminderPreferences(ReminderPreferences prefs) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final sortedSec = prefs.defaultOffsetsSeconds.toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: _reminderPrefsKey,
        value: jsonEncode({
          'remindersEnabled': prefs.remindersEnabled,
          'defaultOffsetsSeconds': sortedSec,
          'defaultOffsetsMinutes': sortedSec
              .map((s) => s ~/ 60)
              .toSet()
              .toList(),
          'migratedDeadlineNodeV2': true,
          'vibrationEnabled': prefs.vibrationEnabled,
          'urgentAlarmModeEnabled': prefs.urgentAlarmModeEnabled,
        }),
        updatedAtUtcMs: nowMs,
      ),
    );
  }

  Stream<int?> watchStatsResetAtUtcMs() {
    return (select(appSettings)..where((s) => s.key.equals(_statsResetAtKey)))
        .watchSingleOrNull()
        .map((row) => row == null ? null : int.tryParse(row.value));
  }

  Future<void> setStatsResetAtUtcMs(int? utcMs) async {
    if (utcMs == null) {
      await (delete(
        appSettings,
      )..where((s) => s.key.equals(_statsResetAtKey))).go();
      return;
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: _statsResetAtKey,
        value: utcMs.toString(),
        updatedAtUtcMs: nowMs,
      ),
    );
  }

  /// 检查本机是否已有用户创建的任务或打卡计划。
  Future<bool> hasLocalUserData() async {
    final anyTask = await (select(tasks)..limit(1)).getSingleOrNull();
    if (anyTask != null) return true;
    final habitsRow = await (select(
      appSettings,
    )..where((s) => s.key.equals(_habitsBookKey))).getSingleOrNull();
    if (habitsRow == null) return false;
    try {
      final decoded = jsonDecode(habitsRow.value) as Map<String, dynamic>;
      final plans = decoded['plans'];
      return plans is List && plans.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// 导出纯结构化用户数据（不含平台通知 ID、照片原文件、API Key 或凭据）。
  Future<Map<String, dynamic>> exportStructuredBackupData({
    bool includeTaskSources = false,
  }) async {
    return transaction(() async {
      final taskRows =
          await (select(tasks)
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get();
      final reminderRows =
          await (select(reminders)..orderBy([
                (r) => OrderingTerm.asc(r.taskId),
                (r) => OrderingTerm.asc(r.triggerAtUtcMs),
                (r) => OrderingTerm.asc(r.offsetMinutes),
              ]))
              .get();
      final settingRows = await (select(appSettings)
            ..where(
              (s) => s.key.isIn([
                _habitsBookKey,
                _reminderPrefsKey,
                _statsResetAtKey,
              ]),
            ))
          .get();

      final settingsMap = {for (final row in settingRows) row.key: row.value};

      Map<String, dynamic>? habitsJson;
      final rawHabits = settingsMap[_habitsBookKey];
      if (rawHabits != null && rawHabits.isNotEmpty) {
        final decoded = jsonDecode(rawHabits);
        if (decoded is Map<String, dynamic>) {
          habitsJson = decoded;
        }
      }

      Map<String, dynamic>? reminderPrefsJson;
      final rawPrefs = settingsMap[_reminderPrefsKey];
      if (rawPrefs != null && rawPrefs.isNotEmpty) {
        final decoded = jsonDecode(rawPrefs);
        if (decoded is Map<String, dynamic>) {
          reminderPrefsJson = decoded;
        }
      }

      final statsResetAtUtcMs = settingsMap[_statsResetAtKey] == null
          ? null
          : int.tryParse(settingsMap[_statsResetAtKey]!);

      List<Map<String, dynamic>>? taskSourceList;
      if (includeTaskSources) {
        final sourceRows = await select(taskSources).get();
        taskSourceList = [
          for (final s in sourceRows)
            {
              'taskId': s.taskId,
              'sourceAssetId': s.sourceAssetId,
              if (s.evidenceText != null) 'evidenceText': s.evidenceText,
            },
        ];
      }

      return {
        'tasks': [
          for (final t in taskRows)
            {
              'id': t.id,
              'title': t.title,
              if (t.courseName != null) 'courseName': t.courseName,
              if (t.description != null) 'description': t.description,
              'startAtUtcMs': t.startAtUtcMs,
              'startZoneId': t.startZoneId,
              'startTimeOrigin': t.startTimeOrigin,
              'deadlineAtUtcMs': t.deadlineAtUtcMs,
              'deadlineZoneId': t.deadlineZoneId,
              if (t.deadlineOriginalText != null)
                'deadlineOriginalText': t.deadlineOriginalText,
              if (t.quadrant != null) 'quadrant': t.quadrant,
              'isCompleted': t.isCompleted,
              if (t.completedAtUtcMs != null)
                'completedAtUtcMs': t.completedAtUtcMs,
              'scheduleRevision': t.scheduleRevision,
              'createdAtUtcMs': t.createdAtUtcMs,
              'updatedAtUtcMs': t.updatedAtUtcMs,
            },
        ],
        'reminders': [
          for (final r in reminderRows)
            {
              'taskId': r.taskId,
              'offsetMinutes': r.offsetMinutes,
              'triggerAtUtcMs': r.triggerAtUtcMs,
              'enabled': r.enabled,
              'scheduleRevision': r.scheduleRevision,
            },
        ],
        'habits': habitsJson,
        'reminderPreferences': reminderPrefsJson,
        'statsResetAtUtcMs': statsResetAtUtcMs,
        if (taskSourceList != null) 'taskSources': taskSourceList,
      };
    });
  }

  /// 在单个 SQLite 事务内恢复结构化数据，重分配本机通知 ID 并重建未来提醒投影与 Outbox。
  /// 返回旧提醒的平台通知 ID 列表供调用方取消系统闹钟。
  Future<List<int>> restoreStructuredBackupData(
    Map<String, dynamic> data, {
    bool restoreTaskSources = false,
  }) {
    return transaction(() async {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final existingReminders = await select(reminders).get();
      final existingProjections = await select(nativeReminderProjection).get();
      final oldIds = <int>{
        ...existingReminders.map((r) => r.platformNotificationId),
        ...existingProjections.map((p) => p.platformNotificationId),
      }.toList();

      await delete(scheduleOutbox).go();
      await delete(nativeReminderProjection).go();
      await delete(reminders).go();
      await delete(taskSources).go();
      await delete(tasks).go();

      final rawTasks = (data['tasks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      final insertedTasks = <String, Map<String, dynamic>>{};

      for (final raw in rawTasks) {
        final id = (raw['id'] as String?)?.trim() ?? '';
        final title = (raw['title'] as String?)?.trim() ?? '';
        if (id.isEmpty || title.isEmpty || insertedTasks.containsKey(id)) {
          continue;
        }
        final startAtUtcMs = (raw['startAtUtcMs'] as num?)?.toInt() ?? nowMs;
        final deadlineAtUtcMs =
            (raw['deadlineAtUtcMs'] as num?)?.toInt() ?? nowMs;
        final scheduleRevision =
            ((raw['scheduleRevision'] as num?)?.toInt() ?? 1) < 1
            ? 1
            : (raw['scheduleRevision'] as num).toInt();
        final isCompleted = raw['isCompleted'] == true;
        final createdAtUtcMs =
            (raw['createdAtUtcMs'] as num?)?.toInt() ?? nowMs;
        final updatedAtUtcMs =
            (raw['updatedAtUtcMs'] as num?)?.toInt() ?? nowMs;

        await into(tasks).insert(
          TasksCompanion.insert(
            id: id,
            title: title,
            courseName: Value(raw['courseName'] as String?),
            description: Value(raw['description'] as String?),
            startAtUtcMs: startAtUtcMs,
            startZoneId: (raw['startZoneId'] as String?) ?? 'UTC',
            startTimeOrigin:
                (raw['startTimeOrigin'] as String?) ?? 'default_now',
            deadlineAtUtcMs: deadlineAtUtcMs,
            deadlineZoneId: (raw['deadlineZoneId'] as String?) ?? 'UTC',
            deadlineOriginalText: Value(raw['deadlineOriginalText'] as String?),
            quadrant: Value(raw['quadrant'] as String?),
            isCompleted: Value(isCompleted),
            completedAtUtcMs: Value(
              (raw['completedAtUtcMs'] as num?)?.toInt(),
            ),
            scheduleRevision: Value(scheduleRevision),
            createdAtUtcMs: createdAtUtcMs,
            updatedAtUtcMs: updatedAtUtcMs,
          ),
        );
        insertedTasks[id] = {
          'title': title,
          'deadlineAtUtcMs': deadlineAtUtcMs,
          'isCompleted': isCompleted,
          'scheduleRevision': scheduleRevision,
        };
      }

      final rawReminders = (data['reminders'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      final dedupReminderKeys = <String>{};

      for (final raw in rawReminders) {
        final taskId = (raw['taskId'] as String?)?.trim() ?? '';
        final taskMeta = insertedTasks[taskId];
        if (taskMeta == null) continue;
        final offsetMinutes = (raw['offsetMinutes'] as num?)?.toInt() ?? 0;
        final triggerAtUtcMs = (raw['triggerAtUtcMs'] as num?)?.toInt();
        if (triggerAtUtcMs == null) continue;
        final dedupKey = '$taskId:$triggerAtUtcMs:$offsetMinutes';
        if (!dedupReminderKeys.add(dedupKey)) continue;

        final enabled = raw['enabled'] != false;
        final revision =
            ((raw['scheduleRevision'] as num?)?.toInt() ??
                    (taskMeta['scheduleRevision'] as int)) <
                1
            ? 1
            : ((raw['scheduleRevision'] as num?)?.toInt() ??
                  (taskMeta['scheduleRevision'] as int));
        final notifId = await allocateNextPlatformNotificationId();

        await into(reminders).insert(
          RemindersCompanion.insert(
            taskId: taskId,
            platformNotificationId: notifId,
            offsetMinutes: offsetMinutes,
            triggerAtUtcMs: triggerAtUtcMs,
            enabled: Value(enabled),
            scheduleRevision: revision,
          ),
        );

        final isCompleted = taskMeta['isCompleted'] == true;
        if (!isCompleted && enabled && triggerAtUtcMs > nowMs) {
          final deadlineMs = taskMeta['deadlineAtUtcMs'] as int;
          final diffSeconds = ((deadlineMs - triggerAtUtcMs) / 1000).round();
          final offsetSeconds = diffSeconds >= 0
              ? diffSeconds
              : offsetMinutes * 60;
          await into(nativeReminderProjection).insert(
            NativeReminderProjectionCompanion.insert(
              platformNotificationId: Value(notifId),
              taskId: taskId,
              scheduleRevision: revision,
              triggerAtUtcMs: triggerAtUtcMs,
              active: const Value(true),
              isCompleted: const Value(false),
              titleSnapshot: taskMeta['title'] as String,
              bodySnapshot: ReminderPlanner.formatOffsetSecondsBody(
                offsetSeconds,
              ),
              projectionVersion: const Value(currentProjectionVersion),
            ),
          );
          await into(scheduleOutbox).insert(
            ScheduleOutboxCompanion.insert(
              commandKey: 'UPSERT:$notifId:r$revision',
              operation: 'UPSERT',
              platformNotificationId: notifId,
              scheduleRevision: revision,
              payloadJson: jsonEncode({
                'taskId': taskId,
                'triggerAtUtcMs': triggerAtUtcMs,
              }),
              createdAtUtcMs: nowMs,
              updatedAtUtcMs: nowMs,
            ),
          );
        }
      }

      if (restoreTaskSources && data['taskSources'] is List<dynamic>) {
        final existingAssets = (await select(sourceAssets).get())
            .map((a) => a.id)
            .toSet();
        for (final raw
            in (data['taskSources'] as List<dynamic>)
                .whereType<Map<String, dynamic>>()) {
          final taskId = raw['taskId'] as String?;
          final assetId = raw['sourceAssetId'] as String?;
          if (taskId == null ||
              assetId == null ||
              !insertedTasks.containsKey(taskId) ||
              !existingAssets.contains(assetId)) {
            continue;
          }
          await into(taskSources).insertOnConflictUpdate(
            TaskSourcesCompanion.insert(
              taskId: taskId,
              sourceAssetId: assetId,
              evidenceText: Value(raw['evidenceText'] as String?),
            ),
          );
        }
      }

      final habits = data['habits'];
      if (habits is Map<String, dynamic>) {
        await into(appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: _habitsBookKey,
            value: jsonEncode(habits),
            updatedAtUtcMs: nowMs,
          ),
        );
      } else {
        await (delete(
          appSettings,
        )..where((s) => s.key.equals(_habitsBookKey))).go();
      }

      final prefs = data['reminderPreferences'];
      if (prefs is Map<String, dynamic>) {
        await into(appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: _reminderPrefsKey,
            value: jsonEncode(prefs),
            updatedAtUtcMs: nowMs,
          ),
        );
      } else {
        await (delete(
          appSettings,
        )..where((s) => s.key.equals(_reminderPrefsKey))).go();
      }

      final resetMs = (data['statsResetAtUtcMs'] as num?)?.toInt();
      if (resetMs != null) {
        await into(appSettings).insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: _statsResetAtKey,
            value: resetMs.toString(),
            updatedAtUtcMs: nowMs,
          ),
        );
      } else {
        await (delete(
          appSettings,
        )..where((s) => s.key.equals(_statsResetAtKey))).go();
      }

      return oldIds;
    });
  }

  static TaskStatsSummary computeStats(
    List<TaskItem> items, {
    DateTime? nowUtc,
    int trendDays = 7,
  }) {
    final now = nowUtc ?? DateTime.now().toUtc();
    final nowMs = now.millisecondsSinceEpoch;
    final nowLocal = now.toLocal();

    var completedCount = 0;
    var pendingCount = 0;
    var dueSoonCount = 0;
    var overdueCount = 0;
    var duePassedTotalCount = 0;
    var onTimeCompletedDuePassedCount = 0;
    var unclassifiedCount = 0;

    final quadrantCounts = <TaskQuadrant, int>{
      for (final q in TaskQuadrant.values) q: 0,
    };
    final dailyCounts = List<int>.filled(trendDays, 0);

    for (final item in items) {
      final status = item.statusAt(now);
      if (status == TaskDerivedStatus.completed) {
        completedCount++;
      } else {
        pendingCount++;
      }
      if (status == TaskDerivedStatus.overdue) {
        overdueCount++;
      }
      if (item.isDueSoonAt(now)) {
        dueSoonCount++;
      }

      // 严格准时率公式：分子分母均限定于已到截止时间的任务集合，绝不超过 100%
      if (item.row.deadlineAtUtcMs <= nowMs) {
        duePassedTotalCount++;
        final completedMs = item.row.completedAtUtcMs;
        if (item.isCompleted &&
            completedMs != null &&
            completedMs <= item.row.deadlineAtUtcMs) {
          onTimeCompletedDuePassedCount++;
        }
      }

      final q = item.quadrant;
      if (q == null) {
        unclassifiedCount++;
      } else {
        quadrantCounts[q] = (quadrantCounts[q] ?? 0) + 1;
      }

      final createdLocal = DateTime.fromMillisecondsSinceEpoch(
        item.row.createdAtUtcMs,
        isUtc: true,
      ).toLocal();
      final startOfToday = DateTime(
        nowLocal.year,
        nowLocal.month,
        nowLocal.day,
      );
      final startOfCreated = DateTime(
        createdLocal.year,
        createdLocal.month,
        createdLocal.day,
      );
      final diffDays = startOfToday.difference(startOfCreated).inDays;
      if (diffDays >= 0 && diffDays < trendDays) {
        dailyCounts[trendDays - 1 - diffDays]++;
      }
    }

    return TaskStatsSummary(
      totalCount: items.length,
      completedCount: completedCount,
      pendingCount: pendingCount,
      dueSoonCount: dueSoonCount,
      overdueCount: overdueCount,
      duePassedTotalCount: duePassedTotalCount,
      onTimeCompletedDuePassedCount: onTimeCompletedDuePassedCount,
      quadrantCounts: quadrantCounts,
      unclassifiedCount: unclassifiedCount,
      dailyCreatedCounts: dailyCounts,
    );
  }
}
