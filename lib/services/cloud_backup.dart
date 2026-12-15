import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/services/backup_codec.dart';
import 'package:tasklens/services/cloud_auth.dart';
import 'package:tasklens/services/cloud_config.dart';
import 'package:tasklens/services/reminders/android_delivery.dart';

class CloudBackupException implements Exception {
  const CloudBackupException(
    this.message, {
    this.code = 'backup_error',
    this.conflictRevision,
    this.conflictUpdatedAtIso,
  });

  final String message;
  final String code;
  final int? conflictRevision;
  final String? conflictUpdatedAtIso;

  @override
  String toString() => message;
}

class CloudBackupMetadata {
  const CloudBackupMetadata({
    required this.schemaVersion,
    required this.backupRevision,
    required this.payloadSha256,
    required this.summary,
    required this.updatedAtIso,
    this.deviceLabel,
  });

  final int schemaVersion;
  final int backupRevision;
  final String payloadSha256;
  final BackupSummary summary;
  final String updatedAtIso;
  final String? deviceLabel;
}

class CloudBackupUploadResult {
  const CloudBackupUploadResult({
    required this.backupRevision,
    required this.updatedAtIso,
    required this.summary,
  });

  final int backupRevision;
  final String updatedAtIso;
  final BackupSummary summary;
}

class RollbackPreview {
  const RollbackPreview({
    required this.savedAtUtcMs,
    required this.summary,
  });

  final int savedAtUtcMs;
  final BackupSummary summary;
}

typedef MutedIdsReader = Future<List<String>> Function();
typedef MutedIdsReplacer = Future<void> Function(List<String> ids);
typedef VoidAsyncCallback = Future<void> Function();
typedef RollbackDirProvider = Future<Directory> Function();

class CloudBackupService {
  CloudBackupService({
    required CloudConfig config,
    required CloudAuthService authService,
    required KeyValueSecretStore secretStore,
    required AppDatabase database,
    required ReminderGateway reminderGateway,
    required HabitStore habitStore,
    DartIoCloudTransport transport = const DartIoCloudTransport(),
    MutedIdsReader? readMutedTaskIds,
    MutedIdsReplacer? replaceMutedTaskIds,
    VoidAsyncCallback? clearPendingNativeMutes,
    VoidAsyncCallback? clearPendingHabitCheckins,
    RollbackDirProvider? rollbackDirectoryProvider,
    DateTime Function()? nowUtc,
  }) : _config = config,
       _auth = authService,
       _secretStore = secretStore,
       _db = database,
       _gateway = reminderGateway,
       _habitStore = habitStore,
       _transport = transport,
       _readMutedTaskIds = readMutedTaskIds ?? AndroidDelivery.mutedTaskIds,
       _replaceMutedTaskIds =
           replaceMutedTaskIds ?? AndroidDelivery.replaceMutedTaskIds,
       _clearPendingNativeMutes =
           clearPendingNativeMutes ?? AndroidDelivery.clearPendingMutes,
       _clearPendingHabitCheckins =
           clearPendingHabitCheckins ?? _defaultClearHabitPending,
       _rollbackDirProvider =
           rollbackDirectoryProvider ?? getApplicationSupportDirectory,
       _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  final CloudConfig _config;
  final CloudAuthService _auth;
  final KeyValueSecretStore _secretStore;
  final AppDatabase _db;
  final ReminderGateway _gateway;
  final HabitStore _habitStore;
  final DartIoCloudTransport _transport;
  final MutedIdsReader _readMutedTaskIds;
  final MutedIdsReplacer _replaceMutedTaskIds;
  final VoidAsyncCallback _clearPendingNativeMutes;
  final VoidAsyncCallback _clearPendingHabitCheckins;
  final RollbackDirProvider _rollbackDirProvider;
  final DateTime Function() _nowUtc;

  static const String _rollbackFileName = 'cloud_backup_rollback_v1.json';

  static Future<void> _defaultClearHabitPending() async {
    if (!Platform.isAndroid) return;
    try {
      await habitChannel.invokeMethod<void>('habitClearPending');
    } catch (_) {
      // 忽略老版本桥接异常，不阻塞恢复主链路。
    }
  }

  Future<File> _rollbackFile() async {
    final dir = await _rollbackDirProvider();
    return File(p.join(dir.path, _rollbackFileName));
  }

  Future<CloudBackupMetadata?> fetchCloudPreview() async {
    final row = await _fetchCloudRow(includePayload: false);
    if (row == null) return null;
    return _rowToMetadata(row);
  }

  Future<CloudBackupUploadResult> backupNow({
    bool forceOverwrite = false,
    String? deviceLabel,
  }) async {
    final session = await _auth.getValidSession();
    final lastUser = await _secretStore.read(_config.lastBackupUserKey);
    final lastRevRaw = await _secretStore.read(_config.lastBackupRevKey);
    var expectedRev = int.tryParse(lastRevRaw ?? '') ?? 0;

    final existingMeta = await fetchCloudPreview();
    if (!forceOverwrite &&
        existingMeta != null &&
        lastUser != null &&
        lastUser.isNotEmpty &&
        lastUser != session.userId) {
      throw CloudBackupException(
        '检测到当前本机曾同步过其他账号，且云端已有备份（第 ${existingMeta.backupRevision} 版）。为防串号覆盖，请先确认是否覆盖云端或先从云端恢复。',
        code: 'cross_account_confirm_required',
        conflictRevision: existingMeta.backupRevision,
        conflictUpdatedAtIso: existingMeta.updatedAtIso,
      );
    }

    if (expectedRev == 0 && existingMeta != null && forceOverwrite) {
      expectedRev = existingMeta.backupRevision;
    }

    final dbExport = await _db.exportStructuredBackupData();
    final mutedIds = await _readMutedTaskIds();
    final pkg = BackupCodec.encodeForCloud(
      databaseExport: dbExport,
      mutedTaskIds: mutedIds,
      exportedAtUtcMs: _nowUtc().millisecondsSinceEpoch,
    );

    final resp = await _sendWithRetry(
      session: session,
      method: 'POST',
      path: '/v1/rdb/rest/rpc/tasklens_save_backup',
      body: {
        'p_schema_version': pkg.schemaVersion,
        'p_expected_revision': expectedRev,
        'p_force': forceOverwrite,
        'p_payload': pkg.payload,
        'p_payload_sha256': pkg.payloadSha256,
        'p_summary': pkg.summary.toJson(),
        if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
          'p_device_label': deviceLabel.trim(),
      },
    );

    final data = _decodeJsonMap(resp);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw CloudBackupException(
        '云端备份上传失败（${resp.statusCode}），请稍后重试',
        code: 'upload_failed',
      );
    }

    if (data['ok'] != true) {
      final code = data['code'] as String? ?? 'upload_rejected';
      if (code == 'revision_conflict') {
        throw CloudBackupException(
          '云端已有更新的备份（来自其他设备），请选择先恢复云端或强制覆盖',
          code: 'revision_conflict',
          conflictRevision: (data['current_revision'] as num?)?.toInt(),
          conflictUpdatedAtIso: data['updated_at'] as String?,
        );
      }
      if (code == 'account_inactive') {
        throw const CloudBackupException(
          '当前账号绑定的邀请码已停用，无法写入云端备份',
          code: 'account_inactive',
        );
      }
      if (code == 'payload_too_large') {
        throw const CloudBackupException(
          '备份数据超过单次 4 MB 上限，请清理部分历史任务后再试',
          code: 'payload_too_large',
        );
      }
      throw CloudBackupException('备份未能保存（$code）', code: code);
    }

    final newRev = (data['backup_revision'] as num?)?.toInt() ?? 1;
    final updatedAt = data['updated_at'] as String? ?? _nowUtc().toIso8601String();
    await _secretStore.write(_config.lastBackupUserKey, session.userId);
    await _secretStore.write(_config.lastBackupRevKey, newRev.toString());
    await _secretStore.delete(_config.pendingRestoreNoticeKey);

    return CloudBackupUploadResult(
      backupRevision: newRev,
      updatedAtIso: updatedAt,
      summary: pkg.summary,
    );
  }

  /// 方案 A：以云端快照为准还原结构化数据（先验校验 -> 自动保存本机回滚副本 -> 事务替换 -> 重建全部提醒）。
  Future<CloudBackupMetadata> restoreFromCloud() async {
    final session = await _auth.getValidSession();
    final row = await _fetchCloudRow(includePayload: true);
    if (row == null) {
      throw const CloudBackupException(
        '云端暂无可恢复的备份，本机现有数据保持不变',
        code: 'empty_cloud',
      );
    }

    final meta = _rowToMetadata(row);
    final Map<String, dynamic> validatedPayload;
    try {
      validatedPayload = BackupCodec.validateAndUnpack(
        schemaVersion: meta.schemaVersion,
        rawPayload: row['payload'],
        expectedSha256: meta.payloadSha256,
      );
    } on FormatException catch (e) {
      throw CloudBackupException(e.message, code: 'invalid_backup');
    }

    await _saveRollbackSnapshot();

    await _applySnapshotAndRebuildReminders(
      validatedPayload,
      restoreTaskSources: false,
    );

    await _secretStore.write(_config.lastBackupUserKey, session.userId);
    await _secretStore.write(
      _config.lastBackupRevKey,
      meta.backupRevision.toString(),
    );
    await _secretStore.delete(_config.pendingRestoreNoticeKey);
    return meta;
  }

  Future<RollbackPreview?> readRollbackPreview() async {
    try {
      final file = await _rollbackFile();
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final savedAt = (decoded['savedAtUtcMs'] as num?)?.toInt() ?? 0;
      final payload = decoded['payload'];
      if (payload is! Map<String, dynamic>) return null;
      return RollbackPreview(
        savedAtUtcMs: savedAt,
        summary: BackupSummary.computeSummary(payload),
      );
    } catch (_) {
      return null;
    }
  }

  Future<RollbackPreview> rollbackLastRestore() async {
    final file = await _rollbackFile();
    if (!await file.exists()) {
      throw const CloudBackupException('未找到可用的本地回滚副本', code: 'no_rollback');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic> ||
        decoded['payload'] is! Map<String, dynamic>) {
      throw const CloudBackupException('本地回滚副本已损坏', code: 'invalid_rollback');
    }
    final payload = decoded['payload'] as Map<String, dynamic>;
    final savedAt = (decoded['savedAtUtcMs'] as num?)?.toInt() ?? 0;
    final preview = RollbackPreview(
      savedAtUtcMs: savedAt,
      summary: BackupSummary.computeSummary(payload),
    );

    await _applySnapshotAndRebuildReminders(
      payload,
      restoreTaskSources: true,
    );
    await file.delete();
    return preview;
  }

  Future<void> _saveRollbackSnapshot() async {
    final currentExport = await _db.exportStructuredBackupData(
      includeTaskSources: true,
    );
    final mutedIds = await _readMutedTaskIds();
    final rollbackPayload = <String, dynamic>{
      ...currentExport,
      'mutedTaskIds': mutedIds,
    };
    final file = await _rollbackFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({
        'savedAtUtcMs': _nowUtc().millisecondsSinceEpoch,
        'payload': rollbackPayload,
      }),
      flush: true,
    );
  }

  Future<void> _applySnapshotAndRebuildReminders(
    Map<String, dynamic> payload, {
    required bool restoreTaskSources,
  }) async {
    final oldNotificationIds = await _db.restoreStructuredBackupData(
      payload,
      restoreTaskSources: restoreTaskSources,
    );

    for (final oldId in oldNotificationIds) {
      try {
        await _gateway.cancel(oldId);
      } catch (_) {
        // 尽力取消旧闹钟，继续重建新闹钟。
      }
    }

    await _clearPendingNativeMutes();
    await _clearPendingHabitCheckins();

    final mutedIds = (payload['mutedTaskIds'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList();
    await _replaceMutedTaskIds(mutedIds);

    final prefs = await _db.loadReminderPreferences();
    await AndroidDelivery.sync(prefs);

    try {
      await _gateway.reconcile();
    } catch (_) {
      // 非 Android 或测试环境兜底不阻断数据恢复。
    }
    await _habitStore.sync();
  }

  Future<Map<String, dynamic>?> _fetchCloudRow({
    required bool includePayload,
  }) async {
    final session = await _auth.getValidSession();
    final selectCols = includePayload
        ? 'schema_version,backup_revision,payload,payload_sha256,summary,device_label,updated_at'
        : 'schema_version,backup_revision,payload_sha256,summary,device_label,updated_at';
    final resp = await _sendWithRetry(
      session: session,
      method: 'GET',
      path: '/v1/rdb/rest/user_backups',
      query: {
        'select': selectCols,
        'limit': '1',
      },
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw CloudBackupException(
        '读取云端备份失败（${resp.statusCode}），请检查网络后重试',
        code: 'fetch_failed',
      );
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! List || decoded.isEmpty) return null;
    final first = decoded.first;
    return first is Map<String, dynamic> ? first : null;
  }

  CloudBackupMetadata _rowToMetadata(Map<String, dynamic> row) {
    final summaryMap = row['summary'] is Map<String, dynamic>
        ? row['summary'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final payloadMap = row['payload'] is Map<String, dynamic>
        ? row['payload'] as Map<String, dynamic>
        : null;
    return CloudBackupMetadata(
      schemaVersion: (row['schema_version'] as num?)?.toInt() ?? 1,
      backupRevision: (row['backup_revision'] as num?)?.toInt() ?? 1,
      payloadSha256: (row['payload_sha256'] as String?) ?? '',
      summary: BackupSummary.fromJson(summaryMap, fallbackPayload: payloadMap),
      updatedAtIso: (row['updated_at'] as String?) ?? '',
      deviceLabel: row['device_label'] as String?,
    );
  }

  Future<CloudHttpResponse> _sendWithRetry({
    required CloudAuthSession session,
    required String method,
    required String path,
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) async {
    var activeSession = session;
    const delays = [Duration(milliseconds: 350), Duration(milliseconds: 900)];
    for (var attempt = 0; attempt <= delays.length; attempt++) {
      try {
        final resp = await _transport.send(
          CloudHttpRequest(
            method: method,
            uri: _config.gatewayUri(path, query),
            headers: {
              HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
              HttpHeaders.authorizationHeader:
                  'Bearer ${activeSession.accessToken}',
            },
            body: body == null ? null : jsonEncode(body),
          ),
        );
        if (resp.statusCode == 401 && attempt == 0) {
          activeSession = await _auth.getValidSession(forceRefresh: true);
          continue;
        }
        if (resp.statusCode >= 500 && attempt < delays.length) {
          await Future<void>.delayed(delays[attempt]);
          continue;
        }
        return resp;
      } on Exception {
        if (attempt >= delays.length) {
          throw const CloudBackupException(
            '网络连接不稳定，云端操作未完成，请稍后重试',
            code: 'network_error',
          );
        }
        await Future<void>.delayed(delays[attempt]);
      }
    }
    throw const CloudBackupException('网络请求失败', code: 'network_error');
  }

  Map<String, dynamic> _decodeJsonMap(CloudHttpResponse resp) {
    if (resp.body.trim().isEmpty) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      return const <String, dynamic>{};
    }
    return const <String, dynamic>{};
  }
}
