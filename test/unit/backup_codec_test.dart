import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/services/backup_codec.dart';

void main() {
  test('编码排除敏感字段并生成稳定 SHA-256 校验值', () {
    final exportMap = <String, dynamic>{
      'tasks': [
        {
          'id': 't1',
          'title': '高数作业',
          'startAtUtcMs': 1000,
          'startZoneId': 'UTC',
          'startTimeOrigin': 'default_now',
          'deadlineAtUtcMs': 9000000,
          'deadlineZoneId': 'UTC',
          'quadrant': 'I',
          'isCompleted': false,
          'scheduleRevision': 1,
          'createdAtUtcMs': 1000,
          'updatedAtUtcMs': 1000,
        },
      ],
      'reminders': [
        {
          'taskId': 't1',
          'offsetMinutes': 30,
          'triggerAtUtcMs': 7200000,
          'enabled': true,
          'scheduleRevision': 1,
        },
      ],
      'habits': {
        'plans': [
          {
            'id': 'p1',
            'name': '背单词',
            'start': 20000,
            'logs': {
              '20000': {'value': 1, 'goal': 1, 'note': '', 'type': 0},
            },
          },
        ],
      },
      'reminderPreferences': {'remindersEnabled': true},
      'statsResetAtUtcMs': 123456,
      'vision': {'key': 'sk-secret'},
    };

    final pkg = BackupCodec.encodeForCloud(
      databaseExport: exportMap,
      mutedTaskIds: ['t1', 't1', ' '],
      exportedAtUtcMs: 55555,
    );

    expect(pkg.schemaVersion, currentBackupSchemaVersion);
    expect(pkg.payload.containsKey('vision'), isFalse);
    expect(pkg.payload['mutedTaskIds'], ['t1']);
    expect(pkg.summary.taskCount, 1);
    expect(pkg.summary.reminderCount, 1);
    expect(pkg.summary.habitPlanCount, 1);
    expect(pkg.summary.habitLogCount, 1);
    expect(pkg.summary.mutedTaskCount, 1);

    // 模拟 PostgreSQL jsonb 返回键顺序变化及数字 1.0 归一化后哈希仍一致
    final reordered = <String, dynamic>{
      'mutedTaskIds': ['t1'],
      'statsResetAtUtcMs': 123456,
      'reminderPreferences': {'remindersEnabled': true},
      'habits': {
        'plans': [
          {
            'logs': {
              '20000': {'type': 0.0, 'note': '', 'goal': 1.0, 'value': 1.0},
            },
            'start': 20000,
            'name': '背单词',
            'id': 'p1',
          },
        ],
      },
      'reminders': pkg.payload['reminders'],
      'tasks': pkg.payload['tasks'],
      'exportedAtUtcMs': 55555,
      'schemaVersion': 1,
    };

    final unpacked = BackupCodec.validateAndUnpack(
      schemaVersion: 1,
      rawPayload: reordered,
      expectedSha256: pkg.payloadSha256,
    );
    expect(unpacked['tasks'], hasLength(1));

    // 篡改任务标题后必须拒绝恢复
    final tampered = Map<String, dynamic>.from(reordered);
    tampered['tasks'] = [
      {
        ...(pkg.payload['tasks'] as List).first as Map<String, dynamic>,
        'title': '被篡改',
      },
    ];
    expect(
      () => BackupCodec.validateAndUnpack(
        schemaVersion: 1,
        rawPayload: tampered,
        expectedSha256: pkg.payloadSha256,
      ),
      throwsFormatException,
    );
  });

  test('数据库导出与事务恢复完整还原任务、打卡与提醒，且重复恢复不产生重复任务', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final futureDeadline = DateTime.now().toUtc().add(const Duration(days: 2));
    await db.createTask(
      taskId: 'task-1',
      title: '人工智能导论实验',
      courseName: 'AI101',
      description: '完成实验报告',
      startAtUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      startZoneId: 'UTC',
      startTimeOrigin: 'default_now',
      deadlineAtUtcMs: futureDeadline.millisecondsSinceEpoch,
      deadlineZoneId: 'UTC',
      quadrant: TaskQuadrant.q1,
      reminderOffsetsSeconds: const [3600, 0],
      remindersEnabled: true,
    );
    await db.saveReminderPreferences(
      const ReminderPreferences(
        remindersEnabled: true,
        defaultOffsetsSeconds: [1800, 0],
        vibrationEnabled: false,
        urgentAlarmModeEnabled: true,
      ),
    );
    await db.setStatsResetAtUtcMs(987654321);
    await db
        .into(db.appSettings)
        .insertOnConflictUpdate(
          AppSettingsCompanion.insert(
            key: 'habits.v1',
            value:
                '{"plans":[{"id":"h1","name":"每日阅读","start":20000,"logs":{"20000":{"value":30,"goal":30,"note":"ok","type":2}}}]}',
            updatedAtUtcMs: 1000,
          ),
        );

    final exported = await db.exportStructuredBackupData();
    final pkg = BackupCodec.encodeForCloud(
      databaseExport: exported,
      mutedTaskIds: const [],
      exportedAtUtcMs: 2000,
    );

    // 破坏本机数据，插入一条无关任务
    await db.createTask(
      taskId: 'dirty-task',
      title: '将被覆盖的本地任务',
      startAtUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      startZoneId: 'UTC',
      startTimeOrigin: 'default_now',
      deadlineAtUtcMs: futureDeadline.millisecondsSinceEpoch,
      deadlineZoneId: 'UTC',
      remindersEnabled: false,
    );

    // 连续恢复两次，校验通知 ID 重分配、旧数据清除与幂等无重复
    await db.restoreStructuredBackupData(pkg.payload);
    final oldIdsSecond = await db.restoreStructuredBackupData(pkg.payload);
    expect(oldIdsSecond, isNotEmpty);

    final allTasks = await db.getAllTasks();
    expect(allTasks, hasLength(1));
    expect(allTasks.first.id, 'task-1');
    expect(allTasks.first.title, '人工智能导论实验');
    expect(allTasks.first.quadrant, TaskQuadrant.q1);
    expect(allTasks.first.reminders, hasLength(2));

    final projections = await db.select(db.nativeReminderProjection).get();
    expect(projections, hasLength(2));
    expect(projections.every((p) => p.active && p.taskId == 'task-1'), isTrue);

    final prefs = await db.loadReminderPreferences();
    expect(prefs.vibrationEnabled, isFalse);
    expect(prefs.urgentAlarmModeEnabled, isTrue);
    expect(prefs.defaultOffsetsSeconds, const [1800, 0]);

    final resetAt = await db.watchStatsResetAtUtcMs().first;
    expect(resetAt, 987654321);
  });
}
