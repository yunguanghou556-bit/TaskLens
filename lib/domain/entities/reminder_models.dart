enum ScheduleStatus {
  exactScheduled('exactScheduled'),
  inexactScheduled('inexactScheduled'),
  permissionDenied('permissionDenied'),
  failed('failed');

  const ScheduleStatus(this.wireValue);
  final String wireValue;

  static ScheduleStatus fromWire(String? raw) {
    for (final status in ScheduleStatus.values) {
      if (status.wireValue == raw) {
        return status;
      }
    }
    return ScheduleStatus.failed;
  }
}

class ReminderPermissionState {
  const ReminderPermissionState({
    required this.notificationsEnabled,
    required this.postNotificationsGranted,
    required this.exactAlarmAllowed,
    required this.channelId,
    required this.channelExists,
    required this.channelImportance,
    required this.channelHasSound,
    required this.channelVibrationEnabled,
    required this.sdkInt,
  });

  final bool notificationsEnabled;
  final bool postNotificationsGranted;
  final bool exactAlarmAllowed;
  final String channelId;
  final bool channelExists;
  final int channelImportance;
  final bool channelHasSound;
  final bool channelVibrationEnabled;
  final int sdkInt;

  bool get canShowNotifications =>
      notificationsEnabled && postNotificationsGranted && channelImportance != 0;
}

class ReminderSchedule {
  const ReminderSchedule({
    required this.platformNotificationId,
    required this.taskId,
    required this.scheduleRevision,
    required this.triggerAtUtcMs,
    required this.titleSnapshot,
    required this.bodySnapshot,
  });

  final int platformNotificationId;
  final String taskId;
  final int scheduleRevision;
  final int triggerAtUtcMs;
  final String titleSnapshot;
  final String bodySnapshot;
}

class ScheduleResult {
  const ScheduleResult({
    required this.status,
    this.reason,
  });

  final ScheduleStatus status;
  final String? reason;
}

class ReconcileResult {
  const ReconcileResult({
    required this.totalActiveFuture,
    required this.scheduledCount,
    required this.exactCount,
    required this.inexactCount,
    required this.failedCount,
    required this.status,
  });

  final int totalActiveFuture;
  final int scheduledCount;
  final int exactCount;
  final int inexactCount;
  final int failedCount;
  final String status;
}

class NativeProjectionReadSnapshot {
  const NativeProjectionReadSnapshot({
    required this.status,
    this.platformNotificationId,
    this.taskId,
    this.scheduleRevision,
    this.triggerAtUtcMs,
    this.active,
    this.isCompleted,
    this.projectionVersion,
    this.errorCode,
  });

  final String status;
  final int? platformNotificationId;
  final String? taskId;
  final int? scheduleRevision;
  final int? triggerAtUtcMs;
  final bool? active;
  final bool? isCompleted;
  final int? projectionVersion;
  final String? errorCode;
}
