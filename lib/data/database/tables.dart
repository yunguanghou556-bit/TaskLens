import 'package:drift/drift.dart';

@DataClassName('TaskRow')
@TableIndex(name: 'idx_tasks_deadline', columns: {#deadlineAtUtcMs})
@TableIndex(
  name: 'idx_tasks_completed_deadline',
  columns: {#isCompleted, #deadlineAtUtcMs},
)
@TableIndex(
  name: 'idx_tasks_quadrant_deadline',
  columns: {#quadrant, #deadlineAtUtcMs},
)
class Tasks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text().withLength(min: 1)();
  TextColumn get courseName => text().nullable()();
  TextColumn get description => text().nullable()();
  IntColumn get startAtUtcMs => integer()();
  TextColumn get startZoneId => text()();
  TextColumn get startTimeOrigin => text()();
  IntColumn get deadlineAtUtcMs => integer()();
  TextColumn get deadlineZoneId => text()();
  TextColumn get deadlineOriginalText => text().nullable()();
  TextColumn get quadrant => text().nullable()();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  IntColumn get completedAtUtcMs => integer().nullable()();
  IntColumn get scheduleRevision => integer().withDefault(const Constant(1))();
  IntColumn get createdAtUtcMs => integer()();
  IntColumn get updatedAtUtcMs => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('SourceAssetRow')
@TableIndex(name: 'idx_source_assets_sha256', columns: {#originalSha256})
class SourceAssets extends Table {
  TextColumn get id => text()();
  TextColumn get privatePath => text().unique()();
  TextColumn get sourceType => text()();
  TextColumn get originalSha256 => text()();
  TextColumn get mimeType => text()();
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();
  IntColumn get fileSizeBytes => integer()();
  IntColumn get createdAtUtcMs => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DataClassName('TaskSourceRow')
class TaskSources extends Table {
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  TextColumn get sourceAssetId =>
      text().references(SourceAssets, #id, onDelete: KeyAction.restrict)();
  TextColumn get evidenceText => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {taskId, sourceAssetId};
}

@DataClassName('ReminderRow')
@TableIndex(
  name: 'idx_reminders_task_enabled_trigger',
  columns: {#taskId, #enabled, #triggerAtUtcMs},
)
class Reminders extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  IntColumn get platformNotificationId => integer().unique()();
  IntColumn get offsetMinutes => integer()();
  IntColumn get triggerAtUtcMs => integer()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  IntColumn get scheduleRevision => integer()();
  IntColumn get lastScheduleAttemptAtUtcMs => integer().nullable()();
  TextColumn get lastScheduleResult => text().nullable()();
}

@DataClassName('NativeReminderProjectionRow')
class NativeReminderProjection extends Table {
  IntColumn get platformNotificationId => integer()();
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.cascade)();
  IntColumn get scheduleRevision => integer()();
  IntColumn get triggerAtUtcMs => integer()();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  BoolColumn get isCompleted => boolean().withDefault(const Constant(false))();
  TextColumn get titleSnapshot => text()();
  TextColumn get bodySnapshot => text()();
  IntColumn get projectionVersion => integer().withDefault(const Constant(1))();

  @override
  Set<Column<Object>> get primaryKey => {platformNotificationId};
}

@DataClassName('ScheduleOutboxRow')
class ScheduleOutbox extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get commandKey => text().unique()();
  TextColumn get operation => text()();
  IntColumn get platformNotificationId => integer()();
  IntColumn get scheduleRevision => integer()();
  TextColumn get payloadJson => text()();
  TextColumn get status => text().withDefault(const Constant('PENDING'))();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  TextColumn get lastErrorCode => text().nullable()();
  IntColumn get createdAtUtcMs => integer()();
  IntColumn get updatedAtUtcMs => integer()();
}

@DataClassName('AppSettingRow')
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAtUtcMs => integer()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
