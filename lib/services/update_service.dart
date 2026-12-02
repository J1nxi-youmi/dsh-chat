import 'dart:convert';

import 'package:http/http.dart' as http;

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.notes,
    required this.releaseUrl,
    this.apkDownloadUrl,
    this.apkName,
  });

  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String notes;
  final String releaseUrl;
  final String? apkDownloadUrl;
  final String? apkName;
}

class AppUpdateService {
  static const String _repo = 'J1nxi-youmi/dsh-chat';

  static List<int> _parseParts(String raw) {
    final match = RegExp(r'\d+(\.\d+)*').firstMatch(raw.replaceFirst(RegExp(r'^v', caseSensitive: false), ''));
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

  static Future<AppUpdateInfo> checkUpdate(String currentVersion) async {
    final resp = await http
        .get(
          Uri.parse(
              'https://api.github.com/repos/$_repo/releases/tags/latest-build'),
          headers: const <String, String>{
            'Accept': 'application/vnd.github+json',
          },
        )
        .timeout(const Duration(seconds: 10));

    if (resp.statusCode != 200) {
      throw Exception('检查更新失败（HTTP ${resp.statusCode}）');
    }

    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final body = (data['body'] ?? '').toString();
    final verMatch =
        RegExp(r'最新版本[：:]\s*v?([0-9]+(?:\.[0-9]+)*)').firstMatch(body);
    final latestVersion = verMatch?.group(1) ?? '0.0.0';

    String notes = body.trim();
    final startIdx = body.indexOf('### 本版更新内容');
    if (startIdx != -1) {
      final rest = body.substring(startIdx + '### 本版更新内容'.length).trim();
      final nextIdx = rest.indexOf('\n### ');
      notes = (nextIdx == -1 ? rest : rest.substring(0, nextIdx)).trim();
    }
    if (notes.isEmpty) notes = '暂无更新说明';

    String? apkUrl;
    String? apkName;
    final assets = data['assets'];
    if (assets is List) {
      for (final a in assets.whereType<Map<String, dynamic>>()) {
        final name = (a['name'] ?? '').toString();
        if (name.toLowerCase().endsWith('.apk')) {
          apkName = name;
          apkUrl = a['browser_download_url']?.toString();
          break;
        }
      }
    }

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      hasUpdate: compareVersions(latestVersion, currentVersion) > 0,
      notes: notes,
      releaseUrl: (data['html_url'] ??
              'https://github.com/$_repo/releases/tag/latest-build')
          .toString(),
      apkDownloadUrl: apkUrl,
      apkName: apkName,
    );
  }
}
