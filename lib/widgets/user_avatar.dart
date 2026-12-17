import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 本地头像内存 + 磁盘缓存：
/// - 服务端头像文件名带时间戳，天然按 URL 区分版本；
/// - 冷启动时直接从本地磁盘秒出，不白屏、不重复消耗流量；
/// - 配合 `cacheWidth` 降采样解码，避免 5~10MB 高分辨率原图撑爆 GPU 纹理导致空白。
class AvatarDiskCache {
  AvatarDiskCache._();

  static Directory? _cacheDir;
  static final Map<String, File> _knownFiles = <String, File>{};
  static final Map<String, Future<File?>> _inflight = <String, Future<File?>>{};
  static final Map<String, DateTime> _failedAt = <String, DateTime>{};

  /// 在 main() 启动阶段初始化缓存目录（耗时约 1~2ms）。
  static Future<void> init() async {
    if (_cacheDir != null) return;
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/qingyu_avatars');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cacheDir = dir;
    } catch (_) {}
  }

  static String _hashUrl(String url) {
    // 64-bit FNV-1a 拆成两个 32 位哈希拼接，避免引入额外依赖且兼容全平台
    int h1 = 0x811c9dc5;
    int h2 = 0x01000193;
    for (final code in url.codeUnits) {
      h1 ^= code;
      h1 = (h1 * 0x01000193) & 0xffffffff;
      h2 ^= (code + 31);
      h2 = (h2 * 0x01000193) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static File? getCachedFileSync(String url) {
    final mem = _knownFiles[url];
    if (mem != null && mem.existsSync()) return mem;
    final dir = _cacheDir;
    if (dir == null) return null;
    final file = File('${dir.path}/${_hashUrl(url)}.img');
    if (file.existsSync() && file.lengthSync() > 0) {
      _knownFiles[url] = file;
      return file;
    }
    return null;
  }

  static Future<File?> fetchAndCache(String url) async {
    final syncHit = getCachedFileSync(url);
    if (syncHit != null) return syncHit;

    final lastFail = _failedAt[url];
    if (lastFail != null &&
        DateTime.now().difference(lastFail) < const Duration(seconds: 15)) {
      return null;
    }

    final existing = _inflight[url];
    if (existing != null) return existing;

    final future = _downloadToDisk(url);
    _inflight[url] = future;
    try {
      return await future;
    } finally {
      _inflight.remove(url);
    }
  }

  static Future<File?> _downloadToDisk(String url) async {
    try {
      await init();
      final dir = _cacheDir;
      if (dir == null) return null;
      final target = File('${dir.path}/${_hashUrl(url)}.img');
      if (await target.exists() && await target.length() > 0) {
        _knownFiles[url] = target;
        return target;
      }

      final resp = await http
          .get(
            Uri.parse(url),
            headers: const <String, String>{'User-Agent': 'qingyu-im'},
          )
          .timeout(const Duration(seconds: 35));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
        _failedAt[url] = DateTime.now();
        return null;
      }

      final tmpFile = File('${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmpFile.writeAsBytes(resp.bodyBytes, flush: true);
      if (await target.exists()) {
        await target.delete();
      }
      await tmpFile.rename(target.path);
      _failedAt.remove(url);
      _knownFiles[url] = target;
      return target;
    } catch (_) {
      _failedAt[url] = DateTime.now();
      return null;
    }
  }
}

/// 通用头像组件：优先展示本地预览字节，其次本地磁盘缓存/服务端头像 URL，最后回退占位。
class QingyuAvatar extends StatefulWidget {
  const QingyuAvatar({
    super.key,
    this.imageUrl,
    this.previewBytes,
    this.size = 44,
    this.isGroup = false,
    this.borderRadius,
  });

  final String? imageUrl;
  final Uint8List? previewBytes;
  final double size;
  final bool isGroup;
  final BorderRadius? borderRadius;

  @override
  State<QingyuAvatar> createState() => _QingyuAvatarState();
}

class _QingyuAvatarState extends State<QingyuAvatar> {
  File? _cachedFile;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _resolveAvatar();
  }

  @override
  void didUpdateWidget(covariant QingyuAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _cachedFile = null;
      _failed = false;
      _resolveAvatar();
    }
  }

  void _resolveAvatar() {
    final url = widget.imageUrl?.trim();
    if (widget.previewBytes != null || url == null || url.isEmpty) return;
    final syncFile = AvatarDiskCache.getCachedFileSync(url);
    if (syncFile != null) {
      _cachedFile = syncFile;
      return;
    }
    unawaited(_loadAsync(url));
  }

  Future<void> _loadAsync(String url) async {
    final file = await AvatarDiskCache.fetchAndCache(url);
    if (!mounted || widget.imageUrl?.trim() != url) return;
    setState(() {
      _cachedFile = file;
      _failed = file == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = widget.size;
    final decodePx = (size * 3).round().clamp(64, 512).toInt();

    if (widget.isGroup &&
        widget.previewBytes == null &&
        (widget.imageUrl == null || widget.imageUrl!.isEmpty)) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: colors.tertiaryContainer,
        foregroundColor: colors.onTertiaryContainer,
        child: Icon(Icons.groups_rounded, size: size * 0.52),
      );
    }

    Widget child;
    if (widget.previewBytes != null) {
      child = Image.memory(
        widget.previewBytes!,
        width: size,
        height: size,
        cacheWidth: decodePx,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallbackAsset(colors),
      );
    } else if (widget.imageUrl != null && widget.imageUrl!.isNotEmpty) {
      final file = _cachedFile;
      if (file != null) {
        child = Image.file(
          file,
          width: size,
          height: size,
          cacheWidth: decodePx,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _fallbackAsset(colors),
        );
      } else if (_failed) {
        child = Image.network(
          widget.imageUrl!,
          width: size,
          height: size,
          cacheWidth: decodePx,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _fallbackAsset(colors),
        );
      } else {
        // 下载中展示柔和占位底色与人像轮廓，杜绝空白洞
        child = _loadingPlaceholder(colors);
      }
    } else {
      child = _fallbackAsset(colors);
    }

    final content = SizedBox(width: size, height: size, child: child);
    if (widget.borderRadius != null) {
      return ClipRRect(borderRadius: widget.borderRadius!, child: content);
    }
    return ClipOval(child: content);
  }

  Widget _loadingPlaceholder(ColorScheme colors) {
    return Container(
      width: widget.size,
      height: widget.size,
      color: colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        widget.isGroup ? Icons.groups_rounded : Icons.person_rounded,
        size: widget.size * 0.5,
        color: colors.onSurfaceVariant.withValues(alpha: 0.45),
      ),
    );
  }

  Widget _fallbackAsset(ColorScheme colors) {
    return Image.asset(
      'assets/avatar.png',
      width: widget.size,
      height: widget.size,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => CircleAvatar(
        radius: widget.size / 2,
        backgroundColor: colors.primaryContainer,
        foregroundColor: colors.onPrimaryContainer,
        child: Icon(Icons.person_rounded, size: widget.size * 0.52),
      ),
    );
  }
}
