import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.tag,
    required this.downloadPageUrl,
    this.highlights = const [],
  });

  final String tag;
  final String downloadPageUrl;
  final List<String> highlights;
}

class UpdateCheck {
  static const officialSite =
      'https://thoughtless-mole-d8e6mfu94e17736-1560728185.tcloudbaseapp.com/#download';
  static const officialManifest =
      'https://thoughtless-mole-d8e6mfu94e17736-1560728185.tcloudbaseapp.com/version.json';
  static const githubLatestPage =
      'https://github.com/yunguanghou556-bit/TaskLens/releases/latest';
  static const releases =
      'https://api.github.com/repos/yunguanghou556-bit/TaskLens/releases/latest';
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

  static String sanitizeHttpsUrl(
    String? raw, {
    String fallback = officialSite,
  }) {
    final trimmed = raw?.trim() ?? '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      return fallback;
    }
    return uri.toString();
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

  static UpdateInfo? parseOfficialManifest(
    String current,
    Map<String, dynamic> data,
  ) {
    final rawTag = (data['tag'] as String?)?.trim() ?? '';
    if (rawTag.isEmpty || !isNewer(current, rawTag)) return null;
    final downloadPageUrl = sanitizeHttpsUrl(
      data['downloadPageUrl'] as String?,
      fallback: officialSite,
    );
    final highlights = (data['highlights'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(4)
        .toList();
    return UpdateInfo(
      tag: rawTag,
      downloadPageUrl: downloadPageUrl,
      highlights: highlights,
    );
  }

  static String? parseGithubRedirectTag(String? location) {
    if (location == null || location.isEmpty) return null;
    final match = RegExp(
      r'/releases/tag/(v?\d+\.\d+(?:\.\d+)?)$',
    ).firstMatch(location.trim());
    return match?[1];
  }

  static Future<String?> check() async => (await checkDetailed())?.tag;

  static Future<UpdateInfo?> checkDetailed() async {
    final current = await _channel.invokeMethod<String>('versionName');
    if (current == null) throw const FormatException('无法读取当前版本');

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 7);
    try {
      // 1. 优先请求国内免 VPN 的 CloudBase 官网版本元数据
      try {
        final req = await client.getUrl(Uri.parse(officialManifest));
        req.followRedirects = false;
        req.headers.set('User-Agent', 'TaskLens/$current');
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (res.statusCode == 200) {
          final raw = await res
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 10));
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final info = parseOfficialManifest(current, decoded);
            if (info != null) return info;
          }
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        // 官网元数据暂时不可用时继续尝试备用源
      }

      // 2. 备用：读取 GitHub Releases 最新跳转头（不消耗 api.github.com 限流配额）
      try {
        final req = await client.getUrl(Uri.parse(githubLatestPage));
        req.followRedirects = false;
        req.headers.set('User-Agent', 'TaskLens/$current');
        final res = await req.close().timeout(const Duration(seconds: 10));
        final location = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>();
        final tag = parseGithubRedirectTag(location);
        if (tag != null) {
          if (!isNewer(current, tag)) return null;
          return UpdateInfo(tag: tag, downloadPageUrl: githubLatestPage);
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        // 回退至 GitHub API
      }

      // 3. 兜底：GitHub API
      final req = await client.getUrl(Uri.parse(releases));
      req.followRedirects = false;
      req.headers.set('User-Agent', 'TaskLens/$current');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode == 404) {
        throw const FormatException('更新源尚未开放或暂无正式版本');
      }
      if (res.statusCode == 403 || res.statusCode == 429) {
        throw const FormatException('检查过于频繁，请稍后再试');
      }
      if (res.statusCode != 200) {
        throw const FormatException('暂时无法访问更新服务');
      }
      final raw = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
      final tag = parseRelease(
        current,
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (tag == null) return null;
      return UpdateInfo(tag: tag, downloadPageUrl: githubLatestPage);
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> open([String? url]) =>
      _channel.invokeMethod<void>('openUpdates', sanitizeHttpsUrl(url));
}
