import 'dart:typed_data';

import 'package:flutter/material.dart';

/// 通用头像组件：优先展示本地预览字节，其次服务端头像 URL，最后回退使用 assets/avatar.png。
class QingyuAvatar extends StatelessWidget {
  const QingyuAvatar({
    super.key,
    this.imageUrl,
    this.previewBytes,
    this.size = 44,
    this.isGroup = false,
  });

  final String? imageUrl;
  final Uint8List? previewBytes;
  final double size;
  final bool isGroup;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    if (isGroup && previewBytes == null && (imageUrl == null || imageUrl!.isEmpty)) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: colors.tertiaryContainer,
        foregroundColor: colors.onTertiaryContainer,
        child: Icon(Icons.groups_rounded, size: size * 0.52),
      );
    }

    Widget child;
    if (previewBytes != null) {
      child = Image.memory(
        previewBytes!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallbackAsset(colors),
      );
    } else if (imageUrl != null && imageUrl!.isNotEmpty) {
      child = Image.network(
        imageUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallbackAsset(colors),
      );
    } else {
      child = _fallbackAsset(colors);
    }

    return ClipOval(
      child: SizedBox(width: size, height: size, child: child),
    );
  }

  Widget _fallbackAsset(ColorScheme colors) {
    return Image.asset(
      'assets/avatar.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => CircleAvatar(
        radius: size / 2,
        backgroundColor: colors.primaryContainer,
        foregroundColor: colors.onPrimaryContainer,
        child: Icon(Icons.person_rounded, size: size * 0.52),
      ),
    );
  }
}
