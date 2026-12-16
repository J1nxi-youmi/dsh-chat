import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import 'user_avatar.dart';

/// 个人资料编辑弹窗：修改昵称与上传自定义头像（单张 ≤ 10MB，支持 jpg/png/webp）。
class ProfileDialog extends StatefulWidget {
  const ProfileDialog({
    super.key,
    required this.backend,
  });

  final QingyuBackend backend;

  @override
  State<ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<ProfileDialog> {
  static const int _maxAvatarBytes = 10 * 1024 * 1024;

  late final TextEditingController _nicknameController;
  Uint8List? _pendingAvatarBytes;
  String? _pendingFilename;
  String? _pendingContentType;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final initial = widget.backend.currentProfile?.displayName ??
        widget.backend.currentSession?.displayName ??
        widget.backend.currentSession?.uid ??
        '';
    _nicknameController = TextEditingController(text: initial);
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  String? _detectImageMime(String filename, Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }

    final lower = filename.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return null;
  }

  Future<void> _pickAvatar() async {
    if (_saving) return;
    setState(() => _errorText = null);

    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (files.isEmpty) return;

      final picked = files.first;
      final path = picked.path;
      if (path == null || path.isEmpty) {
        if (!mounted) return;
        setState(() => _errorText = '无法读取所选图片，请重新选择');
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) {
        if (!mounted) return;
        setState(() => _errorText = '无法读取所选图片，请重新选择');
        return;
      }

      if (bytes.length > _maxAvatarBytes) {
        if (!mounted) return;
        setState(() => _errorText = '头像图片不能超过 10MB');
        return;
      }

      final mime = _detectImageMime(picked.name, bytes);
      if (mime == null) {
        if (!mounted) return;
        setState(() => _errorText = '仅支持 jpg、png、webp 格式的图片');
        return;
      }

      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = bytes;
        _pendingFilename = picked.name;
        _pendingContentType = mime;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorText = '选择图片失败：$e');
    }
  }

  Future<void> _save() async {
    final nickname = _nicknameController.text.trim();
    if (nickname.isEmpty) {
      setState(() => _errorText = '昵称不能为空');
      return;
    }
    if (nickname.length > 32) {
      setState(() => _errorText = '昵称长度不能超过 32 个字符');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      if (_pendingAvatarBytes != null &&
          _pendingFilename != null &&
          _pendingContentType != null) {
        await widget.backend.uploadAvatar(
          bytes: _pendingAvatarBytes!,
          filename: _pendingFilename!,
          contentType: _pendingContentType!,
        );
      }

      final currentNickname = widget.backend.currentProfile?.nickname.trim();
      if (currentNickname != nickname) {
        await widget.backend.updateNickname(nickname);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final currentAvatarUrl = widget.backend.resolveMediaUrl(
      widget.backend.currentProfile?.avatarUrl ??
          widget.backend.currentSession?.avatarUrl,
    );

    return AlertDialog(
      title: const Text('个人资料'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(48),
                onTap: _saving ? null : _pickAvatar,
                child: Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    QingyuAvatar(
                      imageUrl: currentAvatarUrl,
                      previewBytes: _pendingAvatarBytes,
                      size: 84,
                    ),
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.surface,
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        Icons.photo_camera_outlined,
                        size: 16,
                        color: colors.onPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '点击头像更换图片（支持 jpg / png / webp，≤ 10MB）',
              textAlign: TextAlign.center,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _nicknameController,
              enabled: !_saving,
              maxLength: 32,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: '昵称',
                hintText: '输入你的显示昵称',
                border: OutlineInputBorder(),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onPrimary,
                  ),
                )
              : const Text('保存'),
        ),
      ],
    );
  }
}
