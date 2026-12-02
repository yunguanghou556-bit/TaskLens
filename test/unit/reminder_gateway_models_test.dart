import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';

void main() {
  test(
    'ScheduleStatus maps wire values safely without losing failure states',
    () {
      expect(
        ScheduleStatus.fromWire('exactScheduled'),
        ScheduleStatus.exactScheduled,
      );
      expect(
        ScheduleStatus.fromWire('inexactScheduled'),
        ScheduleStatus.inexactScheduled,
      );
      expect(
        ScheduleStatus.fromWire('permissionDenied'),
        ScheduleStatus.permissionDenied,
      );
      expect(ScheduleStatus.fromWire('failed'), ScheduleStatus.failed);
      expect(ScheduleStatus.fromWire('unexpected'), ScheduleStatus.failed);
      expect(ScheduleStatus.fromWire(null), ScheduleStatus.failed);
    },
  );

  test('ReminderPermissionState computes canShowNotifications properly', () {
    const enabled = ReminderPermissionState(
      notificationsEnabled: true,
      postNotificationsGranted: true,
      exactAlarmAllowed: false,
      channelId: 'task_deadline_reminders',
      channelExists: true,
      channelImportance: 4,
      channelHasSound: true,
      channelVibrationEnabled: true,
      sdkInt: 36,
    );
    expect(enabled.canShowNotifications, isTrue);

    const mutedImportance = ReminderPermissionState(
      notificationsEnabled: true,
      postNotificationsGranted: true,
      exactAlarmAllowed: true,
      channelId: 'task_deadline_reminders',
      channelExists: true,
      channelImportance: 0,
      channelHasSound: false,
      channelVibrationEnabled: false,
      sdkInt: 36,
    );
    expect(mutedImportance.canShowNotifications, isFalse);
  });

  test('SanitizedLogger bounds entries and formats structured lines', () {
    final logger = SanitizedLogger(maxEntries: 2);
    logger.log(module: 'ocr', eventCode: 'e1', durationMs: 12);
    logger.log(module: 'ocr', eventCode: 'e2', scheduleId: 1);
    logger.log(module: 'reminder', eventCode: 'e3', detailCode: 'ok');

    expect(logger.entries.length, 2);
    expect(logger.entries.first.eventCode, 'e2');
    expect(logger.exportReport(), contains('[reminder] e3 code=ok'));
  });
}
