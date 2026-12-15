import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tasklens/services/cloud_auth.dart';
import 'package:tasklens/services/cloud_config.dart';

String normalizeInvite(String input) =>
    input.toUpperCase().replaceAll(RegExp(r'[-\s]'), '');

class InviteGate extends StatefulWidget {
  const InviteGate({
    required this.child,
    this.configOverride,
    this.secretStoreOverride,
    this.authServiceOverride,
    super.key,
  });

  final Widget child;
  final CloudConfig? configOverride;
  final KeyValueSecretStore? secretStoreOverride;
  final CloudAuthService? authServiceOverride;

  @override
  State<InviteGate> createState() => _InviteGateState();
}

class _InviteGateState extends State<InviteGate> {
  final _input = TextEditingController();
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();

  late final CloudConfig _config =
      widget.configOverride ?? CloudConfig.fromEnvironment();
  late final KeyValueSecretStore _secretStore =
      widget.secretStoreOverride ?? const FlutterSecureKeyValueStore();
  late final InstallationTokenStore _tokenStore = InstallationTokenStore(
    _secretStore,
    _config,
  );
  late final CloudAuthService _authService =
      widget.authServiceOverride ??
      CloudAuthService(config: _config, secretStore: _secretStore);

  bool _busy = true;
  bool _allowed = false;
  bool _emailMode = false;
  String _message = '';
  EmailOtpChallenge? _challenge;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _input.dispose();
    _emailController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startCooldown([int seconds = 60]) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  Future<bool> _request(String token, String? code) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        _config.gatewayUri('/v1/rdb/rest/rpc/tasklens_activate'),
      );
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_config.publishableKey}',
      );
      request.write(jsonEncode({'invite': code, 'installation': token}));
      final response = await request.close();
      if (response.statusCode != 200) throw const HttpException('激活服务不可用');
      return jsonDecode(await response.transform(utf8.decoder).join()) as bool;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _check([String? code]) async {
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      if (!_config.isConfigured) {
        _message = '此安装包缺少激活配置，请联系开发者';
        return;
      }
      var token = await _tokenStore.readToken();
      if (token == null) {
        if (code == null) return;
        token = await _tokenStore.getOrCreateToken();
      }
      final last = await _tokenStore.readLastVerifiedAtUtc();
      final age = last == null ? null : DateTime.now().toUtc().difference(last);
      if (code == null &&
          age != null &&
          !age.isNegative &&
          age < const Duration(days: 1)) {
        _allowed = true;
        return;
      }
      bool ok;
      try {
        ok = await _request(token, code).timeout(const Duration(seconds: 10));
      } on Exception {
        if (code == null &&
            age != null &&
            !age.isNegative &&
            age < const Duration(days: 7)) {
          _allowed = true;
          return;
        }
        _message = '暂时无法验证，请检查网络后重试';
        return;
      }
      if (ok) {
        await _tokenStore.markVerifiedNow();
        _allowed = true;
        _input.clear();
      } else {
        await _tokenStore.clearLastVerified();
        _message = '邀请码无效、已停用或已在其他设备使用';
      }
    } catch (_) {
      _message = '无法完成激活，请稍后重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendRecoveryOtp() async {
    if (_busy || _cooldownSeconds > 0) return;
    if (!_config.isConfigured) {
      setState(() => _message = '此安装包缺少激活配置，请联系开发者');
      return;
    }
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final challenge = await _authService.sendEmailOtp(
        _emailController.text,
        requireExistingUser: true,
      );
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _message = '验证码已发送至 ${challenge.email}，10 分钟内有效';
      });
      _startCooldown();
    } on CloudAuthException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = '发送验证码失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitEmailRecovery() async {
    final challenge = _challenge;
    if (_busy || challenge == null) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await _authService.verifyEmailOtpAndAuthenticate(
        challenge,
        _otpController.text,
      );
      final label = Platform.isAndroid ? 'Android' : Platform.operatingSystem;
      await _authService.restoreDeviceAccess(deviceLabel: label);
      await _secretStore.write(_config.pendingRestoreNoticeKey, '1');
      if (!mounted) return;
      setState(() {
        _allowed = true;
        _otpController.clear();
      });
    } on CloudAuthException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } catch (_) {
      if (mounted) setState(() => _message = '登录恢复失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || _busy) return;
      final code = normalizeInvite(data?.text ?? '');
      if (!RegExp(r'^[A-Z2-7]{24}$').hasMatch(code)) {
        setState(() => _message = '请先复制一条完整的邀请码');
        return;
      }
      _input.text = code;
      setState(() => _message = '');
    } on PlatformException {
      if (mounted) setState(() => _message = '无法读取剪贴板，请长按输入框粘贴');
    }
  }

  Future<void> _copy() async {
    final text = _input.text.trim();
    if (text.isEmpty) {
      setState(() => _message = '请先输入邀请码');
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted && !_busy) setState(() => _message = '邀请码已复制');
    } on PlatformException {
      if (mounted) setState(() => _message = '复制失败，请长按输入框复制');
    }
  }

  void _submit() {
    final code = normalizeInvite(_input.text);
    if (!RegExp(r'^[A-Z2-7]{24}$').hasMatch(code)) {
      setState(() => _message = '请输入完整的 24 位邀请码');
      return;
    }
    _check(code);
  }

  @override
  Widget build(BuildContext context) {
    if (_allowed) return widget.child;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: _emailMode
                  ? _buildEmailRecoveryForm()
                  : _buildInviteForm(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInviteForm() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.lock_outline, size: 48, color: Colors.deepPurple),
        const SizedBox(height: 16),
        const Text('激活 TaskLens', style: TextStyle(fontSize: 24)),
        const SizedBox(height: 12),
        const Text('首次使用请联网，输入开发者发给你的邀请码。'),
        const SizedBox(height: 20),
        TextField(
          controller: _input,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: '邀请码',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          children: [
            TextButton.icon(
              onPressed: _busy ? null : _paste,
              icon: const Icon(Icons.content_paste),
              label: const Text('粘贴邀请码'),
            ),
            TextButton.icon(
              onPressed: _busy ? null : _copy,
              icon: const Icon(Icons.copy),
              label: const Text('复制邀请码'),
            ),
          ],
        ),
        if (_message.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(_message, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 12),
        if (_busy)
          const CircularProgressIndicator()
        else ...[
          FilledButton(onPressed: _submit, child: const Text('激活并进入')),
          TextButton(onPressed: () => _check(), child: const Text('已激活，重新验证')),
          TextButton(
            onPressed: () => setState(() {
              _emailMode = true;
              _message = '';
            }),
            child: const Text('已有账号，邮箱登录恢复'),
          ),
        ],
      ],
    );
  }

  Widget _buildEmailRecoveryForm() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.mark_email_read_outlined,
          size: 48,
          color: Colors.deepPurple,
        ),
        const SizedBox(height: 16),
        const Text('邮箱登录恢复', style: TextStyle(fontSize: 24)),
        const SizedBox(height: 12),
        const Text(
          '仅限已激活并绑定过邮箱的账号恢复使用；首次使用请返回输入邀请码。',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _emailController,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: '已绑定邮箱',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _otpController,
                enabled: !_busy && _challenge != null,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                maxLength: 8,
                decoration: const InputDecoration(
                  labelText: '邮箱验证码',
                  counterText: '',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: (_busy || _cooldownSeconds > 0)
                  ? null
                  : _sendRecoveryOtp,
              child: Text(
                _cooldownSeconds > 0
                    ? '${_cooldownSeconds}s'
                    : (_challenge == null ? '发送验证码' : '重发'),
              ),
            ),
          ],
        ),
        if (_message.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(_message, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 14),
        if (_busy)
          const CircularProgressIndicator()
        else ...[
          FilledButton(
            onPressed: _challenge == null ? null : _submitEmailRecovery,
            child: const Text('登录并恢复授权'),
          ),
          TextButton(
            onPressed: () => setState(() {
              _emailMode = false;
              _message = '';
            }),
            child: const Text('返回邀请码激活'),
          ),
        ],
      ],
    );
  }
}
