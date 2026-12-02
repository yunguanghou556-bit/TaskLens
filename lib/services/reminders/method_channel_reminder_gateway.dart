import 'package:flutter/services.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';

class MethodChannelReminderGateway implements ReminderGateway {
  MethodChannelReminderGateway({required this._logger}) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const MethodChannel _channel = MethodChannel(
    'com.tasklens.app/reminder_gateway',
  );

  final SanitizedLogger _logger;
  void Function(String taskId)? _deepLinkHandler;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onDeepLinkTaskId') {
      final taskId = call.arguments as String?;
      if (taskId != null && taskId.isNotEmpty) {
        _deepLinkHandler?.call(taskId);
      }
    }
    return null;
  }

  @override
  void setDeepLinkHandler(void Function(String taskId)? handler) {
    _deepLinkHandler = handler;
  }

  @override
  Future<String> getDatabaseCanonicalPath() async {
    final path = await _channel.invokeMethod<String>(
      'getDatabaseCanonicalPath',
    );
    if (path == null || path.isEmpty) {
      throw PlatformException(
        code: 'empty_db_path',
        message: '原生层未返回有效的数据库规范路径',
      );
    }
    return path;
  }

  @override
  Future<ReminderPermissionState> getPermissionState() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getPermissionState',
    );
    if (map == null) {
      throw PlatformException(
        code: 'null_permission_state',
        message: '无法读取原生权限状态',
      );
    }
    return ReminderPermissionState(
      notificationsEnabled: map['notificationsEnabled'] == true,
      postNotificationsGranted: map['postNotificationsGranted'] == true,
      exactAlarmAllowed: map['exactAlarmAllowed'] == true,
      channelId: map['channelId'] as String? ?? 'task_deadline_reminders',
      channelExists: map['channelExists'] == true,
      channelImportance: (map['channelImportance'] as num?)?.toInt() ?? 0,
      channelHasSound: map['channelHasSound'] == true,
      channelVibrationEnabled: map['channelVibrationEnabled'] == true,
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      shouldShowNotificationRationale:
          map['shouldShowNotificationRationale'] == true,
    );
  }

  @override
  Future<NotificationPermissionRequestResult>
  requestNotificationPermission() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'requestNotificationPermission',
    );
    final result = NotificationPermissionRequestResult(
      outcome: NotificationPermissionOutcome.fromWire(
        map?['outcome'] as String?,
      ),
      granted: map?['granted'] == true,
      notificationsEnabled: map?['notificationsEnabled'] == true,
      openedSettings: map?['openedSettings'] == true,
    );
    _logger.log(
      module: 'reminder_gateway',
      eventCode: 'notification_permission_${result.outcome.wireValue}',
      detailCode: result.openedSettings ? 'opened_settings' : null,
    );
    return result;
  }

  @override
  Future<bool> openAppNotificationSettings() async {
    final opened = await _channel.invokeMethod<bool>(
      'openAppNotificationSettings',
    );
    _logger.log(
      module: 'reminder_gateway',
      eventCode: 'open_app_notification_settings',
      detailCode: opened == true ? 'ok' : 'failed',
    );
    return opened == true;
  }

  @override
  Future<void> requestExactAlarmAccess() async {
    await _channel.invokeMethod<void>('requestExactAlarmAccess');
  }

  @override
  Future<void> openNotificationChannelSettings() async {
    await _channel.invokeMethod<void>('openNotificationChannelSettings');
  }

  @override
  Future<ScheduleResult> upsert(ReminderSchedule schedule) async {
    final stopwatch = Stopwatch()..start();
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>('upsert', {
        'platformNotificationId': schedule.platformNotificationId,
        'taskId': schedule.taskId,
        'scheduleRevision': schedule.scheduleRevision,
        'triggerAtUtcMs': schedule.triggerAtUtcMs,
        'titleSnapshot': schedule.titleSnapshot,
        'bodySnapshot': schedule.bodySnapshot,
      });
      stopwatch.stop();
      final status = ScheduleStatus.fromWire(map?['status'] as String?);
      final reason = map?['reason'] as String?;
      _logger.log(
        module: 'reminder_gateway',
        eventCode: 'upsert_${status.wireValue}',
        durationMs: stopwatch.elapsedMilliseconds,
        scheduleId: schedule.platformNotificationId,
        detailCode: reason,
      );
      return ScheduleResult(status: status, reason: reason);
    } on PlatformException catch (e) {
      stopwatch.stop();
      _logger.log(
        module: 'reminder_gateway',
        eventCode: 'upsert_platform_exception',
        durationMs: stopwatch.elapsedMilliseconds,
        scheduleId: schedule.platformNotificationId,
        detailCode: e.code,
      );
      return ScheduleResult(status: ScheduleStatus.failed, reason: e.code);
    }
  }

  @override
  Future<void> cancel(int platformNotificationId) async {
    await _channel.invokeMethod<void>('cancel', {
      'platformNotificationId': platformNotificationId,
    });
    _logger.log(
      module: 'reminder_gateway',
      eventCode: 'cancel_dispatched',
      scheduleId: platformNotificationId,
    );
  }

  @override
  Future<ReconcileResult> reconcile() async {
    final stopwatch = Stopwatch()..start();
    final map = await _channel.invokeMapMethod<String, dynamic>('reconcile');
    stopwatch.stop();
    final result = ReconcileResult(
      totalActiveFuture: (map?['totalActiveFuture'] as num?)?.toInt() ?? 0,
      scheduledCount: (map?['scheduledCount'] as num?)?.toInt() ?? 0,
      exactCount: (map?['exactCount'] as num?)?.toInt() ?? 0,
      inexactCount: (map?['inexactCount'] as num?)?.toInt() ?? 0,
      failedCount: (map?['failedCount'] as num?)?.toInt() ?? 0,
      status: map?['status'] as String? ?? 'unknown',
    );
    _logger.log(
      module: 'reminder_gateway',
      eventCode: 'reconcile_${result.status}',
      durationMs: stopwatch.elapsedMilliseconds,
      detailCode: 'scheduled_${result.scheduledCount}',
    );
    return result;
  }

  @override
  Future<NativeProjectionReadSnapshot> readProjectionForSpike(
    int platformNotificationId,
  ) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'readProjectionForSpike',
      {'platformNotificationId': platformNotificationId},
    );
    return NativeProjectionReadSnapshot(
      status: map?['status'] as String? ?? 'unknown',
      platformNotificationId: (map?['platformNotificationId'] as num?)?.toInt(),
      taskId: map?['taskId'] as String?,
      scheduleRevision: (map?['scheduleRevision'] as num?)?.toInt(),
      triggerAtUtcMs: (map?['triggerAtUtcMs'] as num?)?.toInt(),
      active: map?['active'] as bool?,
      isCompleted: map?['isCompleted'] as bool?,
      projectionVersion: (map?['projectionVersion'] as num?)?.toInt(),
      errorCode: map?['errorCode'] as String?,
    );
  }

  @override
  Future<String?> consumeInitialDeepLinkTaskId() {
    return _channel.invokeMethod<String>('consumeInitialDeepLinkTaskId');
  }
}
