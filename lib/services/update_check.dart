import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

class UpdateCheck {
  static const releases =
      'https://api.github.com/repos/yunguanghou556-bit/TaskLens-Releases/releases/latest';
  static const _channel = MethodChannel('tasklens/share');

  static List<int> _parts(String version) {
    final match = RegExp(r'^v?(\d+)\.(\d+)(?:\.(\d+))?$').firstMatch(version);
    if (match == null) throw const FormatException('暂时无法识别版本号');
    return [for (var i = 1; i <= 3; i++) int.parse(match[i] ?? '0')];
  }

  static bool isNewer(String current, String candidate) {
    final before = _parts(current);
    final after = _parts(candidate);
    for (var i = 0; i < 3; i++) {
      if (before[i] != after[i]) return after[i] > before[i];
    }
    return false;
  }

  static String? parseRelease(String current, Map<String, dynamic> data) {
    if (data['draft'] == true || data['prerelease'] == true) return null;
    final tag = data['tag_name'] as String;
    if (!isNewer(current, tag)) return null;
    final assets = data['assets'] as List<dynamic>;
    if (!assets.whereType<Map<String, dynamic>>().any(
      (a) =>
          a['name'] == 'TaskLens-$tag.apk' &&
          a['state'] == 'uploaded' &&
          (a['size'] as int) > 0,
    )) {
      throw const FormatException('新版安装包还未准备好，请稍后重试');
    }
    return tag;
  }

  static Future<String?> check() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    Future<String?> fetch() async {
      final current = await _channel.invokeMethod<String>('versionName');
      if (current == null) throw const FormatException('无法读取当前版本');
      final req = await client.getUrl(Uri.parse(releases));
      req.followRedirects = false;
      req.headers.set('User-Agent', 'TaskLens/$current');
      final res = await req.close();
      if (res.statusCode == 404) throw const FormatException('更新源尚未开放或暂无正式版本');
      if (res.statusCode == 403 || res.statusCode == 429) {
        throw const FormatException('检查过于频繁，请稍后再试');
      }
      if (res.statusCode != 200) throw const FormatException('暂时无法访问更新服务');
      final raw = await res.transform(utf8.decoder).join();
      return parseRelease(current, jsonDecode(raw) as Map<String, dynamic>);
    }

    try {
      return await fetch().timeout(const Duration(seconds: 12));
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> open() => _channel.invokeMethod<void>('openUpdates');
}
