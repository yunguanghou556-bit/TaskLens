import 'dart:io';
import 'package:flutter/services.dart';
import 'package:tasklens/domain/entities/task_models.dart';

class AndroidDelivery {
  static const _channel = MethodChannel('com.tasklens.app/reminder_gateway');
  static Future<bool> taskMuted(String id, {bool? muted}) async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('taskVibration', {
          'task': id,
          'muted': muted,
        }) ??
        false;
  }

  static Future<List<String>> mutedTaskIds() async {
    if (!Platform.isAndroid) return const [];
    return await _channel.invokeListMethod<String>('getMutedTaskIds') ??
        const [];
  }

  static Future<void> replaceMutedTaskIds(List<String> taskIds) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('replaceMutedTaskIds', {
      'taskIds': taskIds,
    });
  }

  static Future<void> clearPendingMutes() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('clearPendingReminderMutes');
  }

  static Future<String> testPulse() async {
    try {
      return await _channel.invokeMethod<String>('testPulse') ?? '无法检测振动器';
    } catch (_) {
      return '此设备暂不支持振动检测';
    }
  }

  static Future<void> sync(ReminderPreferences prefs) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('configureDelivery', {
      'urgent': prefs.urgentAlarmModeEnabled,
      'vibrate': prefs.vibrationEnabled,
    });
  }

  static Future<bool> hasAutoStartShortcut() async =>
      Platform.isAndroid &&
      await _channel.invokeMethod<bool>('hasAutoStartShortcut') == true;
  static Future<bool> openSettings({bool auto = false}) async =>
      Platform.isAndroid &&
      await _channel.invokeMethod<bool>('openBackgroundSettings', {
            'auto': auto,
          }) ==
          true;
}
