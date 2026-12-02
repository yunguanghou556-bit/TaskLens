import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:tasklens/data/database/tables.dart';

part 'app_database.g.dart';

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
}
