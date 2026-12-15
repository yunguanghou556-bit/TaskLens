import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/services/cloud_auth.dart';
import 'package:tasklens/services/cloud_backup.dart';
import 'package:tasklens/services/cloud_config.dart';

class _MemorySecretStore implements KeyValueSecretStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    data.remove(key);
  }
}

class _FakeReminderGateway implements ReminderGateway {
  final List<int> cancelledIds = [];
  int reconcileCalls = 0;

  @override
  Future<void> cancel(int platformNotificationId) async {
    cancelledIds.add(platformNotificationId);
  }

  @override
  Future<ReconcileResult> reconcile() async {
    reconcileCalls++;
    return const ReconcileResult(
      totalActiveFuture: 1,
      scheduledCount: 1,
      exactCount: 1,
      inexactCount: 0,
      failedCount: 0,
      status: 'ok',
    );
  }

  @override
  Future<String?> consumeInitialDeepLinkTaskId() async => null;

  @override
  Future<String> getDatabaseCanonicalPath() async => '';

  @override
  Future<ReminderPermissionState> getPermissionState() async =>
      const ReminderPermissionState(
        notificationsEnabled: true,
        postNotificationsGranted: true,
        shouldShowNotificationRationale: false,
        exactAlarmAllowed: true,
        channelId: 'c',
        channelExists: true,
        channelImportance: 4,
        channelHasSound: true,
        channelVibrationEnabled: true,
        sdkInt: 35,
      );

  @override
  Future<bool> openAppNotificationSettings() async => true;

  @override
  Future<void> openNotificationChannelSettings() async {}

  @override
  Future<NativeProjectionReadSnapshot> readProjectionForSpike(
    int platformNotificationId,
  ) => throw UnimplementedError();

  @override
  Future<void> requestExactAlarmAccess() async {}

  @override
  Future<NotificationPermissionRequestResult> requestNotificationPermission() =>
      throw UnimplementedError();

  @override
  void setDeepLinkHandler(void Function(String taskId)? handler) {}

  @override
  Future<ScheduleResult> upsert(ReminderSchedule schedule) =>
      throw UnimplementedError();
}

void main() {
  const config = CloudConfig(env: 'test-env-1', publishableKey: 'pub-key-123');

  test('纯邮箱验证码登录/注册路由与未绑码账号拦截', () async {
    final store = _MemorySecretStore();
    await store.write(config.installTokenKey, 'a' * 64);
    final calls = <String>[];
    var restoreResult = <String, dynamic>{
      'ok': false,
      'code': 'account_not_bound',
    };

    final transport = DartIoCloudTransport(
      handler: (req) async {
        calls.add('${req.method} ${req.uri.path}');
        final body = req.body == null
            ? <String, dynamic>{}
            : jsonDecode(req.body!) as Map<String, dynamic>;
        switch (req.uri.path) {
          case '/auth/v1/verification':
            return const CloudHttpResponse(
              statusCode: 200,
              body:
                  '{"verification_id":"v-1","is_user":false,"expires_in":600}',
            );
          case '/auth/v1/verification/verify':
            expect(body['verification_code'], '123456');
            return const CloudHttpResponse(
              statusCode: 200,
              body: '{"verification_token":"vt-1"}',
            );
          case '/auth/v1/signup':
            expect(body['email'], 'user@example.com');
            return const CloudHttpResponse(
              statusCode: 200,
              body:
                  '{"access_token":"at-1","refresh_token":"rt-1","expires_in":7200,"sub":"u-1"}',
            );
          case '/v1/rdb/rest/rpc/tasklens_restore_device':
            return CloudHttpResponse(
              statusCode: 200,
              body: jsonEncode(restoreResult),
            );
          case '/auth/v1/user/signout':
            return const CloudHttpResponse(statusCode: 200, body: '{}');
          default:
            return const CloudHttpResponse(statusCode: 404, body: '{}');
        }
      },
    );

    final auth = CloudAuthService(
      config: config,
      secretStore: store,
      transport: transport,
    );

    final challenge = await auth.sendEmailOtp(' User@Example.com ');
    expect(challenge.email, 'user@example.com');
    expect(challenge.isUser, isFalse);

    final session = await auth.verifyEmailOtpAndAuthenticate(
      challenge,
      '123456',
    );
    expect(session.userId, 'u-1');
    expect(calls, contains('POST /auth/v1/signup'));

    // 未绑定邀请码时恢复必须失败且自动清除本地会话
    await expectLater(
      () => auth.restoreDeviceAccess(deviceLabel: 'pixel'),
      throwsA(
        isA<CloudAuthException>().having(
          (e) => e.code,
          'code',
          'account_not_bound',
        ),
      ),
    );
    expect(await auth.loadSavedSession(), isNull);
    expect(await store.read(config.installLastCheckKey), isNull);

    // 换已绑定账号放行
    restoreResult = {'ok': true, 'code': 'restored', 'user_id': 'u-1'};
    await auth.verifyEmailOtpAndAuthenticate(challenge, '123456');
    await auth.restoreDeviceAccess(deviceLabel: 'pixel');
    expect(await store.read(config.installLastCheckKey), isNotNull);
  });

  test('云端备份上传、空云端保护、版本冲突检测、恢复与一键撤回', () async {
    final store = _MemorySecretStore();
    await store.write(
      config.authSessionKey,
      jsonEncode(
        CloudAuthSession(
          userId: 'u-1',
          email: 'u1@example.com',
          accessToken: 'at-1',
          refreshToken: 'rt-1',
          expiresAtUtcMs: DateTime.now()
              .toUtc()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        ).toJson(),
      ),
    );

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final gateway = _FakeReminderGateway();
    final tempDir = await Directory.systemTemp.createTemp('tasklens_bk_');
    addTearDown(() => tempDir.delete(recursive: true));

    Map<String, dynamic>? serverRow;
    var serverRev = 0;
    var transientErrors = 0;
    var mutedIds = <String>['task-local'];
    var clearedPendingMutes = false;
    var clearedPendingCheckins = false;

    final transport = DartIoCloudTransport(
      handler: (req) async {
        if (req.uri.path == '/v1/rdb/rest/user_backups') {
          if (serverRow == null) {
            return const CloudHttpResponse(statusCode: 200, body: '[]');
          }
          return CloudHttpResponse(
            statusCode: 200,
            body: jsonEncode([serverRow]),
          );
        }
        if (req.uri.path == '/v1/rdb/rest/rpc/tasklens_save_backup') {
          if (transientErrors > 0) {
            transientErrors--;
            return const CloudHttpResponse(statusCode: 503, body: '{}');
          }
          final body = jsonDecode(req.body!) as Map<String, dynamic>;
          final expected = body['p_expected_revision'] as int;
          final force = body['p_force'] == true;
          if (serverRow != null && !force && expected != serverRev) {
            return CloudHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'ok': false,
                'code': 'revision_conflict',
                'current_revision': serverRev,
                'updated_at': '2026-12-15T00:00:00Z',
              }),
            );
          }
          serverRev++;
          serverRow = {
            'schema_version': body['p_schema_version'],
            'backup_revision': serverRev,
            'payload': body['p_payload'],
            'payload_sha256': body['p_payload_sha256'],
            'summary': body['p_summary'],
            'device_label': body['p_device_label'],
            'updated_at': '2026-12-15T01:00:00Z',
          };
          return CloudHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'ok': true,
              'backup_revision': serverRev,
              'updated_at': '2026-12-15T01:00:00Z',
            }),
          );
        }
        return const CloudHttpResponse(statusCode: 404, body: '{}');
      },
    );

    final auth = CloudAuthService(
      config: config,
      secretStore: store,
      transport: transport,
    );
    final backup = CloudBackupService(
      config: config,
      authService: auth,
      secretStore: store,
      database: db,
      reminderGateway: gateway,
      habitStore: HabitStore(db),
      transport: transport,
      readMutedTaskIds: () async => mutedIds,
      replaceMutedTaskIds: (ids) async {
        mutedIds = List<String>.from(ids);
      },
      clearPendingNativeMutes: () async {
        clearedPendingMutes = true;
      },
      clearPendingHabitCheckins: () async {
        clearedPendingCheckins = true;
      },
      rollbackDirectoryProvider: () async => tempDir,
    );

    // 1. 本地写入数据后，空云端恢复不得清空本机
    await db.createTask(
      taskId: 'task-local',
      title: '本机原有任务',
      startAtUtcMs: 1000,
      startZoneId: 'UTC',
      startTimeOrigin: 'default_now',
      deadlineAtUtcMs: DateTime.now()
          .toUtc()
          .add(const Duration(days: 3))
          .millisecondsSinceEpoch,
      deadlineZoneId: 'UTC',
      reminderOffsetsSeconds: const [3600],
      remindersEnabled: true,
    );
    await expectLater(
      () => backup.restoreFromCloud(),
      throwsA(
        isA<CloudBackupException>().having(
          (e) => e.code,
          'code',
          'empty_cloud',
        ),
      ),
    );
    expect(await db.getAllTasks(), hasLength(1));

    // 2. 模拟 1 次 503 自动重试成功备份
    transientErrors = 1;
    final up = await backup.backupNow(deviceLabel: 'phone-a');
    expect(up.backupRevision, 1);
    expect(up.summary.taskCount, 1);

    // 3. 修改本地任务为另一条，再模拟云端版本号已被其他设备推高到 2 -> 触发冲突
    await db.createTask(
      taskId: 'task-new-local',
      title: '本地新增待撤回任务',
      startAtUtcMs: 1000,
      startZoneId: 'UTC',
      startTimeOrigin: 'default_now',
      deadlineAtUtcMs: DateTime.now()
          .toUtc()
          .add(const Duration(days: 4))
          .millisecondsSinceEpoch,
      deadlineZoneId: 'UTC',
      remindersEnabled: false,
    );
    serverRev = 2;
    serverRow!['backup_revision'] = 2;

    await expectLater(
      () => backup.backupNow(),
      throwsA(
        isA<CloudBackupException>().having(
          (e) => e.code,
          'code',
          'revision_conflict',
        ),
      ),
    );

    // 4. 从云端恢复 -> 清掉 task-new-local 并保存本地回滚副本 + 重建提醒 + 清队列
    final restoredMeta = await backup.restoreFromCloud();
    expect(restoredMeta.backupRevision, 2);
    expect((await db.getAllTasks()).map((t) => t.id), ['task-local']);
    expect(clearedPendingMutes, isTrue);
    expect(clearedPendingCheckins, isTrue);
    expect(gateway.reconcileCalls, 1);
    expect(await backup.readRollbackPreview(), isNotNull);

    // 5. 一键撤回上次恢复 -> 找回 task-new-local
    final rolledBack = await backup.rollbackLastRestore();
    expect(rolledBack.summary.taskCount, 2);
    expect((await db.getAllTasks()).map((t) => t.id).toSet(), {
      'task-local',
      'task-new-local',
    });
    expect(await backup.readRollbackPreview(), isNull);
  });
}
