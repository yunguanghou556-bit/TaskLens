import 'dart:convert';
import 'dart:io';

import 'package:tasklens/services/cloud_config.dart';

class CloudAuthException implements Exception {
  const CloudAuthException(this.message, {this.code = 'auth_error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

class EmailOtpChallenge {
  const EmailOtpChallenge({
    required this.verificationId,
    required this.email,
    required this.isUser,
    required this.expiresInSeconds,
  });

  final String verificationId;
  final String email;
  final bool isUser;
  final int expiresInSeconds;
}

class CloudAuthSession {
  const CloudAuthSession({
    required this.userId,
    required this.email,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAtUtcMs,
  });

  final String userId;
  final String email;
  final String accessToken;
  final String refreshToken;
  final int expiresAtUtcMs;

  bool isExpiringSoon([DateTime? now]) {
    final nowMs = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    return nowMs >= expiresAtUtcMs - 120000;
  }

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'email': email,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAtUtcMs': expiresAtUtcMs,
  };

  static CloudAuthSession? fromJson(Map<String, dynamic> json) {
    final userId = (json['userId'] as String?)?.trim() ?? '';
    final email = (json['email'] as String?)?.trim() ?? '';
    final accessToken = (json['accessToken'] as String?)?.trim() ?? '';
    final refreshToken = (json['refreshToken'] as String?)?.trim() ?? '';
    final expiresAtUtcMs = (json['expiresAtUtcMs'] as num?)?.toInt() ?? 0;
    if (userId.isEmpty || accessToken.isEmpty || refreshToken.isEmpty) {
      return null;
    }
    return CloudAuthSession(
      userId: userId,
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtcMs: expiresAtUtcMs,
    );
  }
}

class CloudAccountStatus {
  const CloudAccountStatus({
    required this.bound,
    required this.disabled,
    required this.deviceCount,
    required this.currentDeviceRegistered,
    this.userId,
    this.boundAtIso,
  });

  final bool bound;
  final bool disabled;
  final int deviceCount;
  final bool currentDeviceRegistered;
  final String? userId;
  final String? boundAtIso;
}

typedef CloudHttpHandler =
    Future<CloudHttpResponse> Function(CloudHttpRequest request);

class CloudHttpRequest {
  const CloudHttpRequest({
    required this.method,
    required this.uri,
    required this.headers,
    this.body,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String? body;
}

class CloudHttpResponse {
  const CloudHttpResponse({required this.statusCode, required this.body});

  final int statusCode;
  final String body;
}

/// 纯 Dart HTTPS 客户端，使用 `dart:io` HttpClient（支持测试注入）。
class DartIoCloudTransport {
  const DartIoCloudTransport({
    this.timeout = const Duration(seconds: 15),
    this.handler,
  });

  final Duration timeout;
  final CloudHttpHandler? handler;

  Future<CloudHttpResponse> send(CloudHttpRequest req) async {
    if (handler != null) {
      return handler!(req);
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(req.method, req.uri);
      request.followRedirects = false;
      req.headers.forEach(request.headers.set);
      if (req.body != null) {
        request.add(utf8.encode(req.body!));
      }
      final response = await request.close().timeout(timeout);
      final body = await response.transform(utf8.decoder).join().timeout(timeout);
      return CloudHttpResponse(statusCode: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }
}

/// 封装 CloudBase Auth V3 纯邮箱验证码登录与邀请码绑定/恢复校验。
class CloudAuthService {
  CloudAuthService({
    required CloudConfig config,
    required KeyValueSecretStore secretStore,
    DartIoCloudTransport transport = const DartIoCloudTransport(),
    DateTime Function()? nowUtc,
  }) : _config = config,
       _secretStore = secretStore,
       _tokenStore = InstallationTokenStore(secretStore, config),
       _transport = transport,
       _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  final CloudConfig _config;
  final KeyValueSecretStore _secretStore;
  final InstallationTokenStore _tokenStore;
  final DartIoCloudTransport _transport;
  final DateTime Function() _nowUtc;

  static final RegExp _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  static String normalizeEmail(String raw) => raw.trim().toLowerCase();

  static bool isValidEmail(String raw) => _emailRegex.hasMatch(normalizeEmail(raw));

  void _requireConfigured() {
    if (!_config.isConfigured) {
      throw const CloudAuthException(
        '当前安装包缺少云服务配置，请联系开发者',
        code: 'missing_config',
      );
    }
  }

  Future<CloudAuthSession?> loadSavedSession() async {
    final raw = await _secretStore.read(_config.authSessionKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return CloudAuthSession.fromJson(map);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<void> _saveSession(CloudAuthSession session) {
    return _secretStore.write(
      _config.authSessionKey,
      jsonEncode(session.toJson()),
    );
  }

  Future<void> _clearSession() async {
    await _secretStore.delete(_config.authSessionKey);
  }

  Future<EmailOtpChallenge> sendEmailOtp(
    String rawEmail, {
    bool requireExistingUser = false,
  }) async {
    _requireConfigured();
    final email = normalizeEmail(rawEmail);
    if (!isValidEmail(email)) {
      throw const CloudAuthException('请输入有效的邮箱地址', code: 'invalid_email');
    }
    final deviceId = await _tokenStore.getOrCreateDeviceId();
    final response = await _sendJson(
      method: 'POST',
      path: '/auth/v1/verification',
      bearerToken: _config.publishableKey,
      deviceId: deviceId,
      body: {
        'email': email,
        'target': requireExistingUser ? 'USER' : 'ANY',
      },
    );
    final data = _decodeJsonMap(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _mapHttpAuthError(
        response.statusCode,
        data,
        fallback: '发送验证码失败，请稍后重试',
        requireExistingUser: requireExistingUser,
      );
    }
    final verificationId = (data['verification_id'] as String?)?.trim() ?? '';
    if (verificationId.isEmpty) {
      throw const CloudAuthException('验证码服务返回异常，请稍后重试');
    }
    final isUser = data['is_user'] == true;
    if (requireExistingUser && data.containsKey('is_user') && !isUser) {
      throw const CloudAuthException(
        '该邮箱尚未绑定 TaskLens 账号，首次使用请先输入邀请码进入后再绑定',
        code: 'user_not_found',
      );
    }
    final expiresIn = (data['expires_in'] as num?)?.toInt() ?? 600;
    return EmailOtpChallenge(
      verificationId: verificationId,
      email: email,
      isUser: isUser,
      expiresInSeconds: expiresIn,
    );
  }

  Future<CloudAuthSession> verifyEmailOtpAndAuthenticate(
    EmailOtpChallenge challenge,
    String rawCode,
  ) async {
    _requireConfigured();
    final code = rawCode.trim();
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) {
      throw const CloudAuthException('请输入邮箱收到的数字验证码', code: 'invalid_code');
    }
    final deviceId = await _tokenStore.getOrCreateDeviceId();

    final verifyResp = await _sendJson(
      method: 'POST',
      path: '/auth/v1/verification/verify',
      bearerToken: _config.publishableKey,
      deviceId: deviceId,
      body: {
        'verification_id': challenge.verificationId,
        'verification_code': code,
        'client_id': _config.env,
      },
    );
    final verifyData = _decodeJsonMap(verifyResp);
    if (verifyResp.statusCode < 200 || verifyResp.statusCode >= 300) {
      throw _mapHttpAuthError(
        verifyResp.statusCode,
        verifyData,
        fallback: '验证码错误或已过期，请重新获取',
      );
    }
    final verificationToken =
        (verifyData['verification_token'] as String?)?.trim() ?? '';
    if (verificationToken.isEmpty) {
      throw const CloudAuthException('验证码校验未返回有效凭证，请重试');
    }

    final authPath = challenge.isUser ? '/auth/v1/signin' : '/auth/v1/signup';
    final authBody = challenge.isUser
        ? {'verification_token': verificationToken}
        : {'email': challenge.email, 'verification_token': verificationToken};

    var authResp = await _sendJson(
      method: 'POST',
      path: authPath,
      bearerToken: _config.publishableKey,
      deviceId: deviceId,
      body: authBody,
    );
    var authData = _decodeJsonMap(authResp);

    // 若后端未返回 is_user 或状态竞态，兜底切换一次登录/注册路径。
    if ((authResp.statusCode == 400 ||
            authResp.statusCode == 404 ||
            authResp.statusCode == 409) &&
        _looksLikeWrongAuthRoute(authData, wasSignup: !challenge.isUser)) {
      final fallbackPath = challenge.isUser
          ? '/auth/v1/signup'
          : '/auth/v1/signin';
      final fallbackBody = challenge.isUser
          ? {'email': challenge.email, 'verification_token': verificationToken}
          : {'verification_token': verificationToken};
      authResp = await _sendJson(
        method: 'POST',
        path: fallbackPath,
        bearerToken: _config.publishableKey,
        deviceId: deviceId,
        body: fallbackBody,
      );
      authData = _decodeJsonMap(authResp);
    }

    if (authResp.statusCode < 200 || authResp.statusCode >= 300) {
      throw _mapHttpAuthError(
        authResp.statusCode,
        authData,
        fallback: '邮箱验证登录失败，请稍后重试',
      );
    }

    final session = await _buildSessionFromAuthResponse(
      authData,
      fallbackEmail: challenge.email,
      deviceId: deviceId,
    );
    await _saveSession(session);
    return session;
  }

  Future<CloudAuthSession> getValidSession({bool forceRefresh = false}) async {
    _requireConfigured();
    final saved = await loadSavedSession();
    if (saved == null) {
      throw const CloudAuthException('请先登录账号', code: 'not_logged_in');
    }
    if (!forceRefresh && !saved.isExpiringSoon(_nowUtc())) {
      return saved;
    }
    final deviceId = await _tokenStore.getOrCreateDeviceId();
    final resp = await _sendJson(
      method: 'POST',
      path: '/auth/v1/token',
      bearerToken: _config.publishableKey,
      deviceId: deviceId,
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': saved.refreshToken,
        'client_id': _config.env,
      },
    );
    final data = _decodeJsonMap(resp);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      if (resp.statusCode == 400 ||
          resp.statusCode == 401 ||
          resp.statusCode == 403) {
        await _clearSession();
        throw const CloudAuthException(
          '登录状态已过期，请使用邮箱重新验证登录',
          code: 'session_expired',
        );
      }
      throw _mapHttpAuthError(resp.statusCode, data, fallback: '刷新登录状态失败');
    }
    final refreshed = await _buildSessionFromAuthResponse(
      data,
      fallbackEmail: saved.email,
      fallbackUserId: saved.userId,
      fallbackRefreshToken: saved.refreshToken,
      deviceId: deviceId,
    );
    await _saveSession(refreshed);
    return refreshed;
  }

  /// 已激活用户首次绑定邮箱账号：事务内绑定本机邀请码并登记设备。
  /// 若绑定冲突或邀请码无效，会自动清理本次未绑定会话，避免留下脏登录态。
  Future<void> bindCurrentInstallation({String? deviceLabel}) async {
    final session = await getValidSession();
    final installToken = await _tokenStore.readToken();
    if (installToken == null || installToken.isEmpty) {
      await _clearSession();
      throw const CloudAuthException(
        '未检测到本机激活凭据，请先完成邀请码验证',
        code: 'missing_installation',
      );
    }

    final result = await _callAuthenticatedRpc(
      session: session,
      rpcName: 'tasklens_bind_account',
      params: {
        'installation': installToken,
        if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
          'device_label': deviceLabel.trim(),
      },
    );

    if (result['ok'] == true) {
      await _tokenStore.markVerifiedNow();
      return;
    }

    await _clearSession();
    final code = result['code'] as String? ?? 'bind_failed';
    throw CloudAuthException(_mapBindErrorMessage(code), code: code);
  }

  /// 门禁前的“已有账号，邮箱登录恢复”：仅放行已绑定且未停用邀请码的账号。
  Future<void> restoreDeviceAccess({String? deviceLabel}) async {
    final session = await getValidSession();
    final installToken = await _tokenStore.getOrCreateToken();

    final result = await _callAuthenticatedRpc(
      session: session,
      rpcName: 'tasklens_restore_device',
      params: {
        'installation': installToken,
        if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
          'device_label': deviceLabel.trim(),
      },
    );

    if (result['ok'] == true) {
      await _tokenStore.markVerifiedNow();
      return;
    }

    await _clearSession();
    await _tokenStore.clearLastVerified();
    final code = result['code'] as String? ?? 'restore_failed';
    throw CloudAuthException(_mapRestoreErrorMessage(code), code: code);
  }

  Future<CloudAccountStatus> fetchAccountStatus() async {
    final session = await getValidSession();
    final installToken = await _tokenStore.readToken();
    final result = await _callAuthenticatedRpc(
      session: session,
      rpcName: 'tasklens_account_status',
      params: {'installation': installToken},
    );
    return CloudAccountStatus(
      bound: result['bound'] == true,
      disabled: result['disabled'] == true,
      deviceCount: (result['device_count'] as num?)?.toInt() ?? 0,
      currentDeviceRegistered: result['current_device_registered'] == true,
      userId: result['user_id'] as String?,
      boundAtIso: result['bound_at'] as String?,
    );
  }

  /// 退出登录（仅清理云端会话与令牌，不删除本机任务或激活凭据）。
  Future<void> signOut() async {
    final saved = await loadSavedSession();
    if (saved != null && _config.isConfigured) {
      try {
        final deviceId = await _tokenStore.getOrCreateDeviceId();
        await _sendJson(
          method: 'POST',
          path: '/auth/v1/user/signout',
          bearerToken: saved.accessToken,
          deviceId: deviceId,
          body: const <String, dynamic>{},
        );
      } catch (_) {
        // 断网时也必须允许安全清理本地会话。
      }
    }
    await _clearSession();
  }

  Future<Map<String, dynamic>> _callAuthenticatedRpc({
    required CloudAuthSession session,
    required String rpcName,
    required Map<String, dynamic> params,
  }) async {
    var activeSession = session;
    var resp = await _sendJson(
      method: 'POST',
      path: '/v1/rdb/rest/rpc/$rpcName',
      bearerToken: activeSession.accessToken,
      body: params,
    );
    if (resp.statusCode == 401) {
      activeSession = await getValidSession(forceRefresh: true);
      resp = await _sendJson(
        method: 'POST',
        path: '/v1/rdb/rest/rpc/$rpcName',
        bearerToken: activeSession.accessToken,
        body: params,
      );
    }
    final data = _decodeJsonMap(resp);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw _mapHttpAuthError(
        resp.statusCode,
        data,
        fallback: '云端账号校验失败，请检查网络后重试',
      );
    }
    return data;
  }

  Future<CloudAuthSession> _buildSessionFromAuthResponse(
    Map<String, dynamic> data, {
    required String fallbackEmail,
    required String deviceId,
    String? fallbackUserId,
    String? fallbackRefreshToken,
  }) async {
    final accessToken = (data['access_token'] as String?)?.trim() ?? '';
    final refreshToken =
        (data['refresh_token'] as String?)?.trim() ??
        fallbackRefreshToken ??
        '';
    if (accessToken.isEmpty || refreshToken.isEmpty) {
      throw const CloudAuthException('登录返回凭证不完整，请重试');
    }
    final expiresInSec = (data['expires_in'] as num?)?.toInt() ?? 7200;
    final expiresAtMs =
        _nowUtc().millisecondsSinceEpoch + expiresInSec * 1000;

    var userId = (data['sub'] as String?)?.trim() ??
        _extractSubFromJwt(accessToken) ??
        fallbackUserId ??
        '';
    var email = (data['email'] as String?)?.trim() ?? fallbackEmail;

    if (userId.isEmpty) {
      final meResp = await _sendJson(
        method: 'GET',
        path: '/auth/v1/user/me',
        bearerToken: accessToken,
        deviceId: deviceId,
      );
      final meData = _decodeJsonMap(meResp);
      if (meResp.statusCode >= 200 && meResp.statusCode < 300) {
        userId =
            (meData['sub'] as String?)?.trim() ??
            (meData['uid'] as String?)?.trim() ??
            (meData['id'] as String?)?.trim() ??
            '';
        final remoteEmail = (meData['email'] as String?)?.trim();
        if (remoteEmail != null && remoteEmail.isNotEmpty) {
          email = remoteEmail;
        }
      }
    }

    if (userId.isEmpty) {
      throw const CloudAuthException('未能获取用户身份标识，请重试');
    }

    return CloudAuthSession(
      userId: userId,
      email: email,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAtUtcMs: expiresAtMs,
    );
  }

  String? _extractSubFromJwt(String jwt) {
    final parts = jwt.split('.');
    if (parts.length < 2) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(decoded);
      if (payload is Map<String, dynamic>) {
        final sub = payload['sub'];
        if (sub is String && sub.trim().isNotEmpty) {
          return sub.trim();
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  Future<CloudHttpResponse> _sendJson({
    required String method,
    required String path,
    required String bearerToken,
    String? deviceId,
    Map<String, dynamic>? body,
  }) async {
    try {
      return await _transport.send(
        CloudHttpRequest(
          method: method,
          uri: _config.gatewayUri(path),
          headers: {
            HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
            HttpHeaders.authorizationHeader: 'Bearer $bearerToken',
            if (deviceId != null && deviceId.isNotEmpty) 'x-device-id': deviceId,
          },
          body: body == null ? null : jsonEncode(body),
        ),
      );
    } on Exception {
      throw const CloudAuthException(
        '网络连接失败或服务暂时不可用，请检查网络后重试',
        code: 'network_error',
      );
    }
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

  bool _looksLikeWrongAuthRoute(
    Map<String, dynamic> data, {
    required bool wasSignup,
  }) {
    final err =
        '${data['error'] ?? ''} ${data['error_code'] ?? ''} ${data['error_description'] ?? ''} ${data['message'] ?? ''}'
            .toLowerCase();
    if (wasSignup) {
      return err.contains('exist') ||
          err.contains('already') ||
          err.contains('duplicate');
    }
    return err.contains('not_found') ||
        err.contains('not found') ||
        err.contains('not exist') ||
        err.contains('unregistered');
  }

  CloudAuthException _mapHttpAuthError(
    int statusCode,
    Map<String, dynamic> data, {
    required String fallback,
    bool requireExistingUser = false,
  }) {
    final rawCode =
        (data['error'] ?? data['error_code'] ?? data['code'] ?? '')
            .toString()
            .toLowerCase();
    final rawDesc =
        (data['error_description'] ?? data['message'] ?? data['msg'] ?? '')
            .toString()
            .toLowerCase();
    final combined = '$rawCode $rawDesc';

    if (requireExistingUser &&
        (combined.contains('not_found') ||
            combined.contains('not found') ||
            combined.contains('not exist'))) {
      return const CloudAuthException(
        '该邮箱尚未绑定 TaskLens 账号，首次使用请先输入邀请码进入后再绑定',
        code: 'user_not_found',
      );
    }
    if (combined.contains('rate') ||
        combined.contains('limit') ||
        combined.contains('frequent') ||
        statusCode == 429) {
      return const CloudAuthException(
        '发送或验证过于频繁，请稍等一分钟后再试',
        code: 'rate_limited',
      );
    }
    if (combined.contains('verification') ||
        combined.contains('captcha') ||
        combined.contains('otp') ||
        combined.contains('invalid_grant') ||
        combined.contains('code')) {
      return CloudAuthException(fallback, code: 'verification_failed');
    }
    if (statusCode == 401 || statusCode == 403) {
      return const CloudAuthException(
        '登录凭证无效或权限不足，请重新验证邮箱',
        code: 'unauthorized',
      );
    }
    return CloudAuthException(fallback, code: 'http_$statusCode');
  }

  String _mapBindErrorMessage(String code) => switch (code) {
    'invite_invalid' => '本机激活凭据无效或邀请码已被停用，无法绑定',
    'invite_bound_other' => '该邀请码已绑定过其他邮箱账号，不能重复绑定到新账号',
    'account_bound_other' => '该邮箱账号已绑定其他邀请码，请更换邮箱或直接用原账号恢复',
    'conflict' => '并发绑定冲突，请稍后重试',
    _ => '账号绑定失败，请稍后重试',
  };

  String _mapRestoreErrorMessage(String code) => switch (code) {
    'account_not_bound' =>
      '该邮箱尚未绑定有效邀请码。首次使用请返回输入邀请码激活，进入应用后再到设置里绑定邮箱',
    'invite_disabled' => '该账号关联的邀请码已被停用，请联系开发者处理',
    _ => '未能验证该账号的恢复权限，请稍后重试',
  };
}
