import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 图片 / 文件的复制与保存（Android 端复制可访问链接、走系统保存对话框）。
class ChatFileActions {
  const ChatFileActions._();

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

  static Future<String> copy(
    String url, {
    required bool isImage,
    required String name,
  }) async {
    await Clipboard.setData(ClipboardData(text: url));
    return isImage ? '已复制图片链接' : '已复制文件链接';
  }

  static Future<String> save(String url, String name, String? mime) async {
    final data = await _bytes(url);
    final safe = safeName(name);
    if (Platform.isAndroid) {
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
