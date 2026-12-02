import 'package:tasklens/domain/entities/reminder_models.dart';

abstract interface class ReminderGateway {
  Future<String> getDatabaseCanonicalPath();
  Future<ReminderPermissionState> getPermissionState();
  Future<NotificationPermissionRequestResult> requestNotificationPermission();
  Future<bool> openAppNotificationSettings();
  Future<void> requestExactAlarmAccess();
  Future<void> openNotificationChannelSettings();
  Future<ScheduleResult> upsert(ReminderSchedule schedule);
  Future<void> cancel(int platformNotificationId);
  Future<ReconcileResult> reconcile();
  Future<NativeProjectionReadSnapshot> readProjectionForSpike(
    int platformNotificationId,
  );
  Future<String?> consumeInitialDeepLinkTaskId();
  void setDeepLinkHandler(void Function(String taskId)? handler);
}
