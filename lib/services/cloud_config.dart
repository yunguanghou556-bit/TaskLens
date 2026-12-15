import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 抽象安全存储接口，便于在测试中替换为内存实现。
abstract interface class KeyValueSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements KeyValueSecretStore {
  const FlutterSecureKeyValueStore([
    this._storage = const FlutterSecureStorage(),
  ]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 集中管理 CloudBase 环境配置、网关地址与安全存储键名。
/// 必须保留 1.0 与 0.2.3 的邀请凭据键名 `tasklens.invite.<env>` 不变。
class CloudConfig {
  const CloudConfig({
    required this.env,
    required this.publishableKey,
    this.customGatewayBaseUri,
  });

  static const String compileTimeEnv = String.fromEnvironment('TASKLENS_ENV');
  static const String compileTimeKey = String.fromEnvironment(
    'TASKLENS_PUBLISHABLE_KEY',
  );

  factory CloudConfig.fromEnvironment() {
    return const CloudConfig(
      env: compileTimeEnv,
      publishableKey: compileTimeKey,
    );
  }

  final String env;
  final String publishableKey;
  final Uri? customGatewayBaseUri;

  bool get isConfigured =>
      publishableKey.isNotEmpty && RegExp(r'^[a-z0-9-]+$').hasMatch(env);

  String get installTokenKey => 'tasklens.invite.$env';
  String get installLastCheckKey => '$installTokenKey.last';
  String get authSessionKey => 'tasklens.auth.$env.session';
  String get deviceIdKey => 'tasklens.auth.$env.device_id';
  String get lastBackupUserKey => 'tasklens.auth.$env.last_backup_user_id';
  String get lastBackupRevKey => 'tasklens.auth.$env.last_backup_revision';
  String get pendingRestoreNoticeKey => 'tasklens.auth.$env.restore_notice';

  Uri gatewayUri(String path, [Map<String, String>? queryParameters]) {
    final normalized = path.startsWith('/') ? path : '/$path';
    final base = customGatewayBaseUri;
    if (base != null) {
      final basePath = base.path.endsWith('/')
          ? base.path.substring(0, base.path.length - 1)
          : base.path;
      return base.replace(
        path: '$basePath$normalized',
        queryParameters: queryParameters,
      );
    }
    return Uri.https(
      '$env.api.tcloudbasegateway.com',
      normalized,
      queryParameters,
    );
  }
}

/// 生成并读取本机 64 位十六进制随机安装凭据。
class InstallationTokenStore {
  const InstallationTokenStore(this._store, this._config);

  final KeyValueSecretStore _store;
  final CloudConfig _config;

  Future<String?> readToken() => _store.read(_config.installTokenKey);

  Future<String> getOrCreateToken() async {
    final existing = await readToken();
    if (existing != null && RegExp(r'^[0-9a-f]{64}$').hasMatch(existing)) {
      return existing;
    }
    final random = Random.secure();
    final token = List.generate(
      32,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await _store.write(_config.installTokenKey, token);
    return token;
  }

  Future<String> getOrCreateDeviceId() async {
    final existing = await _store.read(_config.deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await _store.write(_config.deviceIdKey, id);
    return id;
  }

  Future<DateTime?> readLastVerifiedAtUtc() async {
    final raw = await _store.read(_config.installLastCheckKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  Future<void> markVerifiedNow() {
    return _store.write(
      _config.installLastCheckKey,
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  Future<void> clearLastVerified() =>
      _store.delete(_config.installLastCheckKey);
}
