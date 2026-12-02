class PlannedReminder {
  const PlannedReminder({
    required this.offsetMinutes,
    required this.triggerAtUtcMs,
    this.offsetSeconds = 0,
  });

  final int offsetMinutes;
  final int offsetSeconds;
  final int triggerAtUtcMs;
}

class ReminderPlanner {
  static const List<int> defaultPresetOffsetsSeconds = [
    86400,
    3600,
    1800,
    0,
  ];

  static List<PlannedReminder> planForDeadline({
    required int deadlineAtUtcMs,
    required List<int> offsetMinutesList,
    required int nowUtcMs,
  }) {
    return planForDeadlineSeconds(
      deadlineAtUtcMs: deadlineAtUtcMs,
      offsetSecondsList: offsetMinutesList.map((m) => m * 60).toList(),
      nowUtcMs: nowUtcMs,
    );
  }

  static List<PlannedReminder> planForDeadlineSeconds({
    required int deadlineAtUtcMs,
    required List<int> offsetSecondsList,
    required int nowUtcMs,
  }) {
    final uniqueSorted =
        offsetSecondsList.where((s) => s >= 0).toSet().toList()
          ..sort((a, b) => b.compareTo(a));

    final planned = <PlannedReminder>[];
    for (final offsetSec in uniqueSorted) {
      final triggerMs = deadlineAtUtcMs - (offsetSec * 1000);
      if (triggerMs > nowUtcMs) {
        planned.add(
          PlannedReminder(
            offsetMinutes: offsetSec ~/ 60,
            offsetSeconds: offsetSec,
            triggerAtUtcMs: triggerMs,
          ),
        );
      }
    }
    return planned;
  }

  static String formatOffsetLabel(int offsetMinutes) {
    return formatOffsetSecondsLabel(offsetMinutes * 60);
  }

  static String formatOffsetSecondsLabel(int offsetSeconds) {
    if (offsetSeconds == 0) return '截止时刻';
    if (offsetSeconds % 86400 == 0) {
      return '提前 ${offsetSeconds ~/ 86400} 天';
    }
    if (offsetSeconds % 3600 == 0) {
      return '提前 ${offsetSeconds ~/ 3600} 小时';
    }
    if (offsetSeconds % 60 == 0) {
      return '提前 ${offsetSeconds ~/ 60} 分钟';
    }
    return '提前 $offsetSeconds 秒';
  }

  static String formatOffsetSecondsBody(int offsetSeconds) {
    if (offsetSeconds == 0) return '任务已到达截止时刻，请及时处理';
    if (offsetSeconds % 86400 == 0) {
      return '距离截止还有 ${offsetSeconds ~/ 86400} 天';
    }
    if (offsetSeconds % 3600 == 0) {
      return '距离截止还有 ${offsetSeconds ~/ 3600} 小时';
    }
    if (offsetSeconds % 60 == 0) {
      return '距离截止还有 ${offsetSeconds ~/ 60} 分钟';
    }
    return '距离截止还有 $offsetSeconds 秒';
  }
}
