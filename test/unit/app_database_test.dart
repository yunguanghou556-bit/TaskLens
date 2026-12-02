import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test('enables foreign keys on open', () async {
    final diag = await db.readSqliteDiagnostics();
    expect(diag.foreignKeysEnabled, isTrue);
    expect(diag.busyTimeoutMs, 3000);
    expect(diag.sqliteVersion, isNotEmpty);
  });

  test(
    'allocates monotonically increasing platform notification IDs and rejects overflow',
    () async {
      final id1 = await db.allocateNextPlatformNotificationId();
      final id2 = await db.allocateNextPlatformNotificationId();
      final id3 = await db.allocateNextPlatformNotificationId();

      expect(id1, 1);
      expect(id2, 2);
      expect(id3, 3);

      await db
          .into(db.appSettings)
          .insertOnConflictUpdate(
            AppSettingsCompanion.insert(
              key: 'next_platform_notification_id',
              value: (AppDatabase.maxPlatformNotificationId + 1).toString(),
              updatedAtUtcMs: 1000,
            ),
          );

      expect(() => db.allocateNextPlatformNotificationId(), throwsStateError);
    },
  );

  test(
    'creates task, reminder, projection and outbox atomically, bumps revision, completes and deletes',
    () async {
      const taskId = 'task-m0-001';
      final record = await db.createSpikeTaskWithReminder(
        taskId: taskId,
        title: '高数作业第3章',
        triggerAtUtcMs: 2000000,
        deadlineAtUtcMs: 3800000,
        zoneId: 'Asia/Shanghai',
      );

      expect(record.platformNotificationId, 1);
      expect(record.scheduleRevision, 1);

      final projectionAfterCreate =
          await (db.select(db.nativeReminderProjection)..where(
                (p) => p.platformNotificationId.equals(
                  record.platformNotificationId,
                ),
              ))
              .getSingle();
      expect(projectionAfterCreate.active, isTrue);
      expect(projectionAfterCreate.isCompleted, isFalse);
      expect(projectionAfterCreate.scheduleRevision, 1);

      final newRevision = await db.bumpSpikeScheduleRevision(
        taskId: taskId,
        platformNotificationId: record.platformNotificationId,
        newTriggerAtUtcMs: 2500000,
        newDeadlineAtUtcMs: 4300000,
      );
      expect(newRevision, 2);

      final projectionAfterBump =
          await (db.select(db.nativeReminderProjection)..where(
                (p) => p.platformNotificationId.equals(
                  record.platformNotificationId,
                ),
              ))
              .getSingle();
      expect(projectionAfterBump.scheduleRevision, 2);
      expect(projectionAfterBump.triggerAtUtcMs, 2500000);

      await db.markSpikeTaskCompleted(taskId);
      final projectionAfterComplete =
          await (db.select(db.nativeReminderProjection)..where(
                (p) => p.platformNotificationId.equals(
                  record.platformNotificationId,
                ),
              ))
              .getSingle();
      expect(projectionAfterComplete.active, isFalse);
      expect(projectionAfterComplete.isCompleted, isTrue);

      final deletedIds = await db.deleteSpikeTask(taskId);
      expect(deletedIds, [record.platformNotificationId]);

      final projectionAfterDelete =
          await (db.select(db.nativeReminderProjection)..where(
                (p) => p.platformNotificationId.equals(
                  record.platformNotificationId,
                ),
              ))
              .getSingleOrNull();
      expect(projectionAfterDelete, isNull);

      final cancelOutbox = await (db.select(
        db.scheduleOutbox,
      )..where((o) => o.operation.equals('CANCEL'))).getSingleOrNull();
      expect(cancelOutbox, isNotNull);
    },
  );
}
