import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pasteboard/pasteboard.dart';
import 'package:path_provider/path_provider.dart';

/// 图片 / 文件的复制与保存：语义与 legacy 的 `chat_file_actions.dart` 一致。
/// 手机端「复制」复制可访问链接（Android 剪贴板不支持图片/文件），桌面端走系统剪贴板。
class ChatFileActions {
  const ChatFileActions._();

  static bool get _desktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static String safeName(String name) {
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return safe.isEmpty ? 'attachment' : safe;
  }

  static Future<Uint8List> _bytes(String url) async {
    final response = await http.get(Uri.parse(url));
    if (response.statusCode != 200) {
      throw Exception('下载失败（HTTP ${response.statusCode}）');
    }
    return response.bodyBytes;
  }

  static Future<File> _tempFile(
    String url,
    String name,
  ) async {
    final data = await _bytes(url);
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/qingyu-${DateTime.now().millisecondsSinceEpoch}-${safeName(name)}',
    );
    await file.writeAsBytes(data, flush: true);
    return file;
  }

  static Future<String> copy(
    String url, {
    required bool isImage,
    required String name,
  }) async {
    try {
      if (_desktop) {
        if (isImage) {
          final data = await _bytes(url);
          await Pasteboard.writeImage(data);
          return '已复制图片';
        }
        final file = await _tempFile(url, name);
        final ok = await Pasteboard.writeFiles(<String>[file.path]);
        return ok ? '已复制文件' : '复制文件失败';
      }
    } catch (_) {
      // 桌面剪贴板失败时退回复制链接。
    }
    await Clipboard.setData(ClipboardData(text: url));
    return isImage ? '已复制图片链接' : '已复制文件链接';
  }

  static Future<String> save(String url, String name, String? mime) async {
    final data = await _bytes(url);
    final safe = safeName(name);
    if (Platform.isAndroid || Platform.isIOS) {
      final target = await FilePicker.saveFile(
        fileName: safe,
        bytes: data,
        mimeType: (mime == null || mime.isEmpty)
            ? 'application/octet-stream'
            : mime,
      );
      if (target == null) return '已取消保存';
      return '已保存到 $target';
    }
    final dir = await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/$safe');
    await file.writeAsBytes(data, flush: true);
    return '已保存到 ${file.path}';
  }
}
