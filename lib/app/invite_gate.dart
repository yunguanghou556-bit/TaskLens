import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

String normalizeInvite(String input) =>
    input.toUpperCase().replaceAll(RegExp(r'[-\s]'), '');

class InviteGate extends StatefulWidget {
  const InviteGate({required this.child, super.key});
  final Widget child;

  @override
  State<InviteGate> createState() => _InviteGateState();
}

class _InviteGateState extends State<InviteGate> {
  static const _storage = FlutterSecureStorage();
  static const _key = String.fromEnvironment('TASKLENS_PUBLISHABLE_KEY');
  static const _env = String.fromEnvironment('TASKLENS_ENV');
  static const _id = 'tasklens.invite.$_env';
  final _input = TextEditingController();
  bool _busy = true;
  bool _allowed = false;
  String _message = '';

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<bool> _request(String token, String? code) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(
        Uri.https(
          '$_env.api.tcloudbasegateway.com',
          '/v1/rdb/rest/rpc/tasklens_activate',
        ),
      );
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_key');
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
      if (_key.isEmpty || !RegExp(r'^[a-z0-9-]+$').hasMatch(_env)) {
        _message = '此安装包缺少激活配置，请联系开发者';
        return;
      }
      var token = await _storage.read(key: _id);
      if (token == null) {
        if (code == null) return;
        final random = Random.secure();
        token = List.generate(
          32,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        await _storage.write(key: _id, value: token);
      }
      final last = await _storage.read(key: '$_id.last');
      final age = last == null
          ? null
          : DateTime.now().difference(DateTime.parse(last));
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
        await _storage.write(
          key: '$_id.last',
          value: DateTime.now().toUtc().toIso8601String(),
        );
        _allowed = true;
        _input.clear();
      } else {
        await _storage.delete(key: '$_id.last');
        _message = '邀请码无效、已停用或已在其他设备使用';
      }
    } catch (_) {
      _message = '无法完成激活，请稍后重试';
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.lock_outline,
                    size: 48,
                    color: Colors.deepPurple,
                  ),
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
                  if (_message.isNotEmpty) Text(_message),
                  if (_busy)
                    const CircularProgressIndicator()
                  else ...[
                    FilledButton(
                      onPressed: _submit,
                      child: const Text('激活并进入'),
                    ),
                    TextButton(
                      onPressed: () => _check(),
                      child: const Text('已激活，重新验证'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
