import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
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

  test('NotificationPermissionOutcome maps wire values cleanly', () {
    expect(
      NotificationPermissionOutcome.fromWire('granted'),
      NotificationPermissionOutcome.granted,
    );
    expect(
      NotificationPermissionOutcome.fromWire('openedSettings'),
      NotificationPermissionOutcome.openedSettings,
    );
    expect(
      NotificationPermissionOutcome.fromWire('invalid'),
      NotificationPermissionOutcome.unknown,
    );

    const req = NotificationPermissionRequestResult(
      outcome: NotificationPermissionOutcome.openedSettings,
      granted: true,
      notificationsEnabled: false,
      openedSettings: true,
    );
    expect(req.canShowNotifications, isFalse);
  });

  test('OcrDocument stores stage diagnostics and error details', () {
    const doc = OcrDocument(
      fullText: '',
      blocks: [],
      durationMs: 14,
      engineId: 'mlkit_bundled_chinese_v2',
      errorCode: 'platform_error',
      errorMessage: 'IllegalStateException',
      stageDiagnostics: [
        OcrStageDiagnostic(
          stage: 'image_load',
          passed: true,
          durationMs: 4,
          summary: 'bytes=1234',
        ),
        OcrStageDiagnostic(
          stage: 'recognizer_init',
          passed: false,
          durationMs: 6,
          exceptionType: 'java.lang.IllegalStateException',
        ),
      ],
    );
    expect(doc.isSuccess, isFalse);
    expect(doc.stageDiagnostics.length, 2);
    expect(doc.stageDiagnostics[1].passed, isFalse);
  });
}
