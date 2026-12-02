import 'package:tasklens/data/database/app_database.dart';

enum TaskQuadrant {
  q1('I', '重要且紧急', '立即处理'),
  q2('II', '重要但不紧急', '计划安排'),
  q3('III', '不重要但紧急', '尽快处理'),
  q4('IV', '不重要也不紧急', '适当处理');

  const TaskQuadrant(this.code, this.label, this.actionHint);

  final String code;
  final String label;
  final String actionHint;

  static TaskQuadrant? fromCode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final value in TaskQuadrant.values) {
      if (value.code == raw) return value;
    }
    return null;
  }
}

enum TaskDerivedStatus {
  notStarted('未开始'),
  inProgress('进行中'),
  completed('已完成'),
  overdue('已逾期');

  const TaskDerivedStatus(this.label);
  final String label;
}

class TaskSourceLink {
  const TaskSourceLink({required this.asset, this.evidenceText});

  final SourceAssetRow asset;
  final String? evidenceText;
}

class TaskItem {
  const TaskItem({
    required this.row,
    required this.reminders,
    required this.sources,
  });

  final TaskRow row;
  final List<ReminderRow> reminders;
  final List<TaskSourceLink> sources;

  String get id => row.id;
  String get title => row.title;
  String? get courseName => row.courseName;
  String? get description => row.description;
  bool get isCompleted => row.isCompleted;
  TaskQuadrant? get quadrant => TaskQuadrant.fromCode(row.quadrant);

  DateTime get startAtLocal => DateTime.fromMillisecondsSinceEpoch(
    row.startAtUtcMs,
    isUtc: true,
  ).toLocal();

  DateTime get deadlineAtLocal => DateTime.fromMillisecondsSinceEpoch(
    row.deadlineAtUtcMs,
    isUtc: true,
  ).toLocal();

  TaskDerivedStatus statusAt(DateTime nowUtc) {
    if (row.isCompleted) return TaskDerivedStatus.completed;
    final nowMs = nowUtc.millisecondsSinceEpoch;
    if (nowMs >= row.deadlineAtUtcMs) return TaskDerivedStatus.overdue;
    if (nowMs < row.startAtUtcMs) return TaskDerivedStatus.notStarted;
    return TaskDerivedStatus.inProgress;
  }

  bool isDueSoonAt(
    DateTime nowUtc, {
    Duration window = const Duration(hours: 48),
  }) {
    if (row.isCompleted) return false;
    final nowMs = nowUtc.millisecondsSinceEpoch;
    final limitMs = nowUtc.add(window).millisecondsSinceEpoch;
    return row.deadlineAtUtcMs > nowMs && row.deadlineAtUtcMs <= limitMs;
  }

  int reminderOffsetSecondsFor(ReminderRow reminder) {
    final diffSec = ((row.deadlineAtUtcMs - reminder.triggerAtUtcMs) / 1000)
        .round();
    if (diffSec < 0) return reminder.offsetMinutes * 60;
    return diffSec;
  }

  bool isTodayAt(DateTime nowLocal) {
    if (row.isCompleted) return false;
    final d = deadlineAtLocal;
    return d.year == nowLocal.year &&
        d.month == nowLocal.month &&
        d.day == nowLocal.day;
  }
}

class ReminderPreferences {
  const ReminderPreferences({
    this.remindersEnabled = true,
    this.defaultOffsetsSeconds = const [86400, 3600, 1800, 0],
    this.vibrationEnabled = true,
    this.urgentAlarmModeEnabled = false,
  });

  final bool remindersEnabled;
  final List<int> defaultOffsetsSeconds;
  final bool vibrationEnabled;
  final bool urgentAlarmModeEnabled;

  List<int> get defaultOffsetsMinutes =>
      defaultOffsetsSeconds.map((s) => s ~/ 60).toSet().toList();

  ReminderPreferences copyWith({
    bool? remindersEnabled,
    List<int>? defaultOffsetsSeconds,
    bool? vibrationEnabled,
    bool? urgentAlarmModeEnabled,
  }) {
    return ReminderPreferences(
      remindersEnabled: remindersEnabled ?? this.remindersEnabled,
      defaultOffsetsSeconds:
          defaultOffsetsSeconds ?? this.defaultOffsetsSeconds,
      vibrationEnabled: vibrationEnabled ?? this.vibrationEnabled,
      urgentAlarmModeEnabled:
          urgentAlarmModeEnabled ?? this.urgentAlarmModeEnabled,
    );
  }
}

class TaskStatsSummary {
  const TaskStatsSummary({
    required this.totalCount,
    required this.completedCount,
    required this.pendingCount,
    required this.dueSoonCount,
    required this.overdueCount,
    required this.duePassedTotalCount,
    required this.onTimeCompletedDuePassedCount,
    required this.quadrantCounts,
    required this.unclassifiedCount,
    required this.dailyCreatedCounts,
  });

  final int totalCount;
  final int completedCount;
  final int pendingCount;
  final int dueSoonCount;
  final int overdueCount;
  final int duePassedTotalCount;
  final int onTimeCompletedDuePassedCount;
  final Map<TaskQuadrant, int> quadrantCounts;
  final int unclassifiedCount;
  final List<int> dailyCreatedCounts;

  /// 严格口径：已到期任务中在截止时间前完成的占比（分母为 0 时返回 null）。
  double? get onTimeRatePercent {
    if (duePassedTotalCount <= 0) return null;
    return (onTimeCompletedDuePassedCount / duePassedTotalCount) * 100.0;
  }
}
