class PlannedReminder {
  const PlannedReminder({
    required this.offsetMinutes,
    required this.triggerAtUtcMs,
  });

  final int offsetMinutes;
  final int triggerAtUtcMs;
}

class ReminderPlanner {
  static List<PlannedReminder> planForDeadline({
    required int deadlineAtUtcMs,
    required List<int> offsetMinutesList,
    required int nowUtcMs,
  }) {
    final uniqueSorted = offsetMinutesList.where((m) => m >= 0).toSet().toList()
      ..sort((a, b) => b.compareTo(a));

    final planned = <PlannedReminder>[];
    for (final offset in uniqueSorted) {
      final triggerMs = deadlineAtUtcMs - (offset * 60 * 1000);
      if (triggerMs > nowUtcMs) {
        planned.add(
          PlannedReminder(offsetMinutes: offset, triggerAtUtcMs: triggerMs),
        );
      }
    }
    return planned;
  }

  static String formatOffsetLabel(int offsetMinutes) {
    if (offsetMinutes == 0) return '截止时刻';
    if (offsetMinutes % 1440 == 0) {
      return '提前 ${offsetMinutes ~/ 1440} 天';
    }
    if (offsetMinutes % 60 == 0) {
      return '提前 ${offsetMinutes ~/ 60} 小时';
    }
    return '提前 $offsetMinutes 分钟';
  }
}
