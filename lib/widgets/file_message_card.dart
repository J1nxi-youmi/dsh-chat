import 'package:flutter/material.dart';

import '../theme/qingyu_theme.dart';

/// 字节数转人类可读：34.02MB / 812KB / 1.2GB。
String formatFileSize(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  const units = <String>['B', 'KB', 'MB', 'GB'];
  double value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = unit == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(value >= 100 ? 0 : 2);
  return '$text${units[unit]}';
}

class _FileType {
  const _FileType(this.label, this.color);
  final String label;
  final Color color;
}

_FileType _fileTypeOf(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot >= 0 && dot < name.length - 1
      ? name.substring(dot + 1).toLowerCase()
      : '';
  switch (ext) {
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
      return _FileType(ext.toUpperCase(), const Color(0xFF3B82F6));
    case 'pdf':
      return const _FileType('PDF', Color(0xFFE5484D));
    case 'doc':
    case 'docx':
      return const _FileType('DOC', Color(0xFF2B6CB0));
    case 'xls':
    case 'xlsx':
    case 'csv':
      return const _FileType('XLS', Color(0xFF1E8E3E));
    case 'ppt':
    case 'pptx':
      return const _FileType('PPT', Color(0xFFEA580C));
    case 'apk':
      return const _FileType('APK', Color(0xFF16A34A));
    case 'mp3':
    case 'm4a':
    case 'wav':
      return const _FileType('音频', Color(0xFF8B5CF6));
    case 'mp4':
    case 'mov':
      return const _FileType('视频', Color(0xFF0EA5E9));
    case 'txt':
    case 'md':
    case 'json':
      return const _FileType('TXT', Color(0xFF64748B));
    default:
      return _FileType(ext.isEmpty ? '文件' : ext.toUpperCase(), const Color(0xFF64748B));
  }
}

/// 文件消息卡片：文件名 + 大小 + 类型图标 + 底部长条（对齐 QQ 的文件消息）。
class FileMessageCard extends StatelessWidget {
  const FileMessageCard({
    super.key,
    required this.name,
    required this.size,
    this.onTap,
    this.progress,
    this.trailing,
  });

  final String name;
  final int? size;
  final VoidCallback? onTap;

  /// 0–1：上传/下载进度；负数表示不确定进度动画；null 表示已完成（显示满条）。
  final double? progress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final type = _fileTypeOf(name);
    final done = progress == null || progress! >= 1;
    final indeterminate = progress != null && progress! < 0;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 236,
        decoration: BoxDecoration(
          color: Haiwu.surface(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Haiwu.divider(context), width: 0.6),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            color: Haiwu.textPrimary(context),
                          ),
                        ),
                        if (formatFileSize(size).isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            formatFileSize(size),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Haiwu.textSecondary(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: type.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      type.label,
                      style: TextStyle(
                        fontSize: type.label.length > 3 ? 9 : 11,
                        fontWeight: FontWeight.w700,
                        color: type.color,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 6),
                    trailing!,
                  ],
                ],
              ),
            ),
            SizedBox(
              height: 3,
              child: done
                  ? Container(color: Haiwu.brand.withValues(alpha: 0.85))
                  : LinearProgressIndicator(
                      value: indeterminate ? null : progress,
                      minHeight: 3,
                      backgroundColor: Haiwu.surfaceAlt(context),
                      valueColor:
                          const AlwaysStoppedAnimation<Color>(Haiwu.brand),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
