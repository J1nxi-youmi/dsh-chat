import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.notes,
    required this.releaseUrl,
    this.publishedAt,
    this.apkDownloadUrl,
    this.apkName,
    this.apkSize,
  });

  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String notes;
  final String releaseUrl;
  final DateTime? publishedAt;
  final String? apkDownloadUrl;
  final String? apkName;
  final int? apkSize;
}

class UpdateCancelToken {
  bool _cancelled = false;
  http.Client? _client;

  bool get isCancelled => _cancelled;

  void attach(http.Client client) {
    _client = client;
  }

  void cancel() {
    _cancelled = true;
    _client?.close();
  }
}

class AppUpdateService {
  static const String _repo = 'J1nxi-youmi/dsh-chat';

  /// 全局最近一次检测到的版本信息，供「我的」页实时显示红点与新版提示。
  static final ValueNotifier<AppUpdateInfo?> latestInfo =
      ValueNotifier<AppUpdateInfo?>(null);
  static DateTime? _lastSilentCheckAt;

  /// 轻量静默检测（10 分钟内复用缓存，失败静默忽略）。
  static Future<AppUpdateInfo?> checkSilently(String currentVersion) async {
    final now = DateTime.now();
    if (_lastSilentCheckAt != null &&
        now.difference(_lastSilentCheckAt!) < const Duration(minutes: 10) &&
        latestInfo.value != null) {
      return latestInfo.value;
    }
    _lastSilentCheckAt = now;
    try {
      return await checkUpdate(currentVersion);
    } catch (_) {
      return latestInfo.value;
    }
  }

  static List<int> _parseParts(String raw) {
    final match = RegExp(r'\d+(\.\d+)*')
        .firstMatch(raw.replaceFirst(RegExp(r'^v', caseSensitive: false), ''));
    if (match == null) return const <int>[0, 0, 0];
    return match.group(0)!.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  static int compareVersions(String a, String b) {
    final pa = _parseParts(a);
    final pb = _parseParts(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (int i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// 严格过滤同仓库 `plugin-v*` 预发布，只认 App 的 Release。
  static bool _looksLikeAppRelease(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return false;
    final tag = (json['tag_name'] ?? '').toString().toLowerCase();
    if (tag.startsWith('plugin-')) return false;
    final body = (json['body'] ?? '').toString();
    if (RegExp(r'<!--[^>]*\bbuild:\d+').hasMatch(body)) return true;
    final assets = json['assets'];
    if (assets is List) {
      return assets.whereType<Map<String, dynamic>>().any((a) {
        final name = (a['name'] ?? '').toString().toLowerCase();
        return name.endsWith('.apk') ||
            name.endsWith('setup.exe') ||
            name.endsWith('windows.zip');
      });
    }
    return false;
  }

  static String _cleanNotes(String body) {
    var text = body.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final startIdx = text.indexOf('### 本版更新内容');
    if (startIdx != -1) {
      final rest = text.substring(startIdx + '### 本版更新内容'.length).trim();
      final nextIdx = rest.indexOf('\n### ');
      text = (nextIdx == -1 ? rest : rest.substring(0, nextIdx)).trim();
    } else {
      final cut = text.indexOf(RegExp(r'\n#{1,6}\s*(下载|校验)'));
      if (cut > 0) text = text.substring(0, cut);
    }
    text = text.replaceAll(RegExp(r'^.*每个版本的改动见.*$', multiLine: true), '');
    text = text.replaceAll(RegExp(r'```[a-zA-Z]*'), '');
    text = text.replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '');
    text = text.replaceAll('**', '');
    text = text.replaceAll(RegExp(r'^\s*[-*]\s+', multiLine: true), '· ');
    final cleaned = text.trim();
    return cleaned.isEmpty ? '暂无更新说明' : cleaned;
  }

  static Future<AppUpdateInfo> checkUpdate(String currentVersion) async {
    const headers = <String, String>{
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'qingyu-im',
    };

    Map<String, dynamic>? picked;

    // 优先遍历 releases 列表并严格过滤 plugin-v*，避免 /releases/latest 指向插件。
    try {
      final listResp = await http
          .get(
            Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=20'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (listResp.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(listResp.bodyBytes));
        if (decoded is List) {
          for (final item in decoded.whereType<Map<String, dynamic>>()) {
            if (_looksLikeAppRelease(item)) {
              picked = item;
              break;
            }
          }
        }
      }
    } catch (_) {
      // 回退到 latest-build 标签
    }

    if (picked == null) {
      final resp = await http
          .get(
            Uri.parse(
                'https://api.github.com/repos/$_repo/releases/tags/latest-build'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        throw Exception('检查更新失败（HTTP ${resp.statusCode}）');
      }
      final one = jsonDecode(utf8.decode(resp.bodyBytes));
      if (one is Map<String, dynamic> && _looksLikeAppRelease(one)) {
        picked = one;
      }
    }

    if (picked == null) {
      throw Exception('未找到可用的 App 发布版本');
    }

    final body = (picked['body'] ?? '').toString();
    final verMatch =
        RegExp(r'最新版本[：:]\s*v?([0-9]+(?:\.[0-9]+)*)').firstMatch(body);
    final tagRaw = (picked['tag_name'] ?? '').toString();
    final tagMatch = RegExp(r'v?(\d+\.\d+(?:\.\d+)*)').firstMatch(tagRaw);
    final latestVersion =
        verMatch?.group(1) ?? tagMatch?.group(1) ?? '0.0.0';

    String? apkUrl;
    String? apkName;
    int? apkSize;
    final assets = picked['assets'];
    if (assets is List) {
      for (final a in assets.whereType<Map<String, dynamic>>()) {
        final name = (a['name'] ?? '').toString();
        if (name.toLowerCase().endsWith('.apk')) {
          apkName = name;
          apkUrl = a['browser_download_url']?.toString();
          apkSize = (a['size'] as num?)?.toInt();
          break;
        }
      }
    }

    final result = AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      hasUpdate: compareVersions(latestVersion, currentVersion) > 0,
      notes: _cleanNotes(body),
      releaseUrl: (picked['html_url'] ??
              'https://github.com/$_repo/releases/tag/latest-build')
          .toString(),
      publishedAt: DateTime.tryParse(
        (picked['published_at'] ?? '').toString(),
      )?.toLocal(),
      apkDownloadUrl: apkUrl,
      apkName: apkName,
      apkSize: apkSize,
    );
    latestInfo.value = result;
    _lastSilentCheckAt = DateTime.now();
    return result;
  }

  /// App 内流式下载 APK 并调起系统安装器（支持实时进度与取消）。
  static Future<String> downloadAndInstall(
    AppUpdateInfo info, {
    void Function(double progress, int receivedBytes, int totalBytes)? onProgress,
    UpdateCancelToken? cancelToken,
  }) async {
    final url = info.apkDownloadUrl;
    if (url == null || url.isEmpty) {
      final uri = Uri.tryParse(info.releaseUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return '已在浏览器打开 Release 页面';
    }

    if (!Platform.isAndroid) {
      final uri = Uri.tryParse(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return '已在浏览器开始下载';
    }

    final client = http.Client();
    cancelToken?.attach(client);
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'qingyu-im';
      final response =
          await client.send(req).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw Exception('下载失败（HTTP ${response.statusCode}）');
      }

      final total = response.contentLength ?? info.apkSize ?? 0;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/qingyu-update.apk');
      if (await file.exists()) {
        await file.delete();
      }

      final sink = file.openWrite();
      int received = 0;
      try {
        await for (final chunk in response.stream) {
          if (cancelToken?.isCancelled == true) {
            await sink.close();
            if (await file.exists()) await file.delete();
            throw Exception('已取消下载');
          }
          sink.add(chunk);
          received += chunk.length;
          if (onProgress != null) {
            final ratio = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
            onProgress(ratio, received, total);
          }
        }
        await sink.flush();
        await sink.close();
      } catch (e) {
        await sink.close();
        rethrow;
      }

      final opened = await OpenFilex.open(file.path);
      if (opened.type != ResultType.done) {
        throw Exception('无法调起安装器：${opened.message}');
      }
      return '下载完成，请在系统弹窗中点击「安装」';
    } finally {
      client.close();
    }
  }
}
