import 'dart:convert';
import 'package:crypto/crypto.dart';

const int currentBackupSchemaVersion = 1;

class BackupSummary {
  const BackupSummary({
    required this.taskCount,
    required this.pendingTaskCount,
    required this.completedTaskCount,
    required this.reminderCount,
    required this.habitPlanCount,
    required this.habitLogCount,
    required this.mutedTaskCount,
  });

  final int taskCount;
  final int pendingTaskCount;
  final int completedTaskCount;
  final int reminderCount;
  final int habitPlanCount;
  final int habitLogCount;
  final int mutedTaskCount;

  Map<String, dynamic> toJson() => {
    'taskCount': taskCount,
    'pendingTaskCount': pendingTaskCount,
    'completedTaskCount': completedTaskCount,
    'reminderCount': reminderCount,
    'habitPlanCount': habitPlanCount,
    'habitLogCount': habitLogCount,
    'mutedTaskCount': mutedTaskCount,
    'includesPhotos': false,
  };

  static BackupSummary fromJson(
    Map<String, dynamic> json, {
    Map<String, dynamic>? fallbackPayload,
  }) {
    if (json.containsKey('taskCount')) {
      return BackupSummary(
        taskCount: (json['taskCount'] as num?)?.toInt() ?? 0,
        pendingTaskCount: (json['pendingTaskCount'] as num?)?.toInt() ?? 0,
        completedTaskCount: (json['completedTaskCount'] as num?)?.toInt() ?? 0,
        reminderCount: (json['reminderCount'] as num?)?.toInt() ?? 0,
        habitPlanCount: (json['habitPlanCount'] as num?)?.toInt() ?? 0,
        habitLogCount: (json['habitLogCount'] as num?)?.toInt() ?? 0,
        mutedTaskCount: (json['mutedTaskCount'] as num?)?.toInt() ?? 0,
      );
    }
    if (fallbackPayload != null) {
      return computeSummary(fallbackPayload);
    }
    return const BackupSummary(
      taskCount: 0,
      pendingTaskCount: 0,
      completedTaskCount: 0,
      reminderCount: 0,
      habitPlanCount: 0,
      habitLogCount: 0,
      mutedTaskCount: 0,
    );
  }

  static BackupSummary computeSummary(Map<String, dynamic> payload) {
    final tasks = (payload['tasks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    var completed = 0;
    for (final task in tasks) {
      if (task['isCompleted'] == true) completed++;
    }
    final reminders = (payload['reminders'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .length;
    final habits = payload['habits'];
    var planCount = 0;
    var logCount = 0;
    if (habits is Map<String, dynamic>) {
      final plans = (habits['plans'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      planCount = plans.length;
      for (final plan in plans) {
        final logs = plan['logs'];
        if (logs is Map<String, dynamic>) {
          logCount += logs.length;
        }
      }
    }
    final muted =
        (payload['mutedTaskIds'] as List<dynamic>? ?? const []).length;
    return BackupSummary(
      taskCount: tasks.length,
      pendingTaskCount: tasks.length - completed,
      completedTaskCount: completed,
      reminderCount: reminders,
      habitPlanCount: planCount,
      habitLogCount: logCount,
      mutedTaskCount: muted,
    );
  }
}

class EncodedBackupPackage {
  const EncodedBackupPackage({
    required this.schemaVersion,
    required this.payload,
    required this.payloadSha256,
    required this.summary,
  });

  final int schemaVersion;
  final Map<String, dynamic> payload;
  final String payloadSha256;
  final BackupSummary summary;
}

class BackupCodec {
  const BackupCodec._();

  static const Set<String> _forbiddenTopKeys = {
    'vision',
    'apiKey',
    'api_key',
    'accessToken',
    'refreshToken',
    'installation',
    'invite',
  };

  /// 对 JSON 值做递归规范化（Map 键按字典序稳定排序），确保服务端 jsonb 往返后哈希仍完全一致。
  static Object? canonicalizeJsonValue(Object? value) {
    if (value is Map) {
      final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
      final result = <String, dynamic>{};
      for (final key in sortedKeys) {
        result[key] = canonicalizeJsonValue(value[key]);
      }
      return result;
    }
    if (value is List) {
      return [for (final item in value) canonicalizeJsonValue(item)];
    }
    if (value is num) {
      if (value is double && value.isFinite && value == value.roundToDouble()) {
        return value.toInt();
      }
      return value;
    }
    return value;
  }

  static String computeCanonicalSha256(Map<String, dynamic> payload) {
    final canonical = canonicalizeJsonValue(payload);
    final encoded = jsonEncode(canonical);
    return sha256.convert(utf8.encode(encoded)).toString();
  }

  static EncodedBackupPackage encodeForCloud({
    required Map<String, dynamic> databaseExport,
    required List<String> mutedTaskIds,
    required int exportedAtUtcMs,
  }) {
    final cleanMuted =
        mutedTaskIds
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    final payload = <String, dynamic>{
      'schemaVersion': currentBackupSchemaVersion,
      'exportedAtUtcMs': exportedAtUtcMs,
      'tasks': databaseExport['tasks'] ?? const <dynamic>[],
      'reminders': databaseExport['reminders'] ?? const <dynamic>[],
      'habits': databaseExport['habits'],
      'reminderPreferences': databaseExport['reminderPreferences'],
      'statsResetAtUtcMs': databaseExport['statsResetAtUtcMs'],
      'mutedTaskIds': cleanMuted,
    };

    for (final forbidden in _forbiddenTopKeys) {
      payload.remove(forbidden);
    }

    final canonical = canonicalizeJsonValue(payload) as Map<String, dynamic>;
    final hash = sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
    final summary = BackupSummary.computeSummary(canonical);

    return EncodedBackupPackage(
      schemaVersion: currentBackupSchemaVersion,
      payload: canonical,
      payloadSha256: hash,
      summary: summary,
    );
  }

  /// 校验云端恢复包的版本、基本结构与 SHA-256 完整性。
  static Map<String, dynamic> validateAndUnpack({
    required int schemaVersion,
    required dynamic rawPayload,
    required String expectedSha256,
  }) {
    if (schemaVersion < 1 || schemaVersion > currentBackupSchemaVersion) {
      throw FormatException('当前应用版本不支持备份格式 v$schemaVersion，请先更新 TaskLens');
    }
    if (rawPayload is! Map<String, dynamic>) {
      throw const FormatException('云端备份内容格式无效');
    }
    final payload = Map<String, dynamic>.from(rawPayload);
    if (payload['tasks'] is! List || payload['reminders'] is! List) {
      throw const FormatException('云端备份缺少任务或提醒列表');
    }
    final actualSha = computeCanonicalSha256(payload);
    if (actualSha != expectedSha256.toLowerCase()) {
      throw const FormatException('云端备份完整性校验失败，已中止恢复以保护本机数据');
    }
    return payload;
  }
}
