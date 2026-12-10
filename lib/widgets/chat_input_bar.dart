import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../theme/qingyu_theme.dart';
import 'file_message_card.dart';

/// 待发附件：选完先挂在输入胶囊上方，随文字一起发。
class PendingAttachment {
  PendingAttachment({
    required this.id,
    required this.name,
    required this.kind,
    required this.bytes,
    required this.contentType,
    this.progress = 0,
    this.uploadedMediaId,
  });

  final String id;
  final String name;
  final String kind;
  final Uint8List bytes;
  final String contentType;
  double progress;
  String? uploadedMediaId;

  /// 只有真正在上传时才显示转圈遮罩。
  bool uploadingNow = false;

  bool get isImage => kind == 'image';
  bool get uploading => uploadingNow;
}

/// 底部独立悬浮输入胶囊：`+` 常驻、中间多行输入、`😊` 表情、最右 `🎤 ↔ ➤` 动态切换。
class ChatInputBar extends StatefulWidget {
  const ChatInputBar({
    super.key,
    required this.controller,
    required this.onSendText,
    required this.onSendVoice,
    required this.onPickFiles,
    required this.onOpenStickers,
    required this.pending,
    required this.onRemovePending,
    this.enabled = true,
    this.hintText = '输入消息…',
    this.showSticker = true,
  });

  final TextEditingController controller;
  final VoidCallback onSendText;
  final void Function(String path, double seconds) onSendVoice;
  final VoidCallback onPickFiles;
  final VoidCallback onOpenStickers;
  final List<PendingAttachment> pending;
  final ValueChanged<PendingAttachment> onRemovePending;
  final bool enabled;
  final String hintText;
  final bool showSticker;

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final AudioRecorder _recorder = AudioRecorder();
  Timer? _recordTimer;
  String? _recordPath;
  DateTime? _recordStarted;
  bool _recording = false;
  bool _recordCancelled = false;
  bool _starting = false;
  Offset? _recordOrigin;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    _recordTimer?.cancel();
    _recorder.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  bool get _hasContent =>
      widget.controller.text.trim().isNotEmpty || widget.pending.isNotEmpty;

  Future<void> _startRecording() async {
    if (_recording || _starting) return;
    _starting = true;
    _recordCancelled = false;
    try {
      if (!await _recorder.hasPermission()) {
        _toast('没有麦克风权限');
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/qingyu_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );
      _recordPath = path;
      _recordStarted = DateTime.now();
      _elapsed = Duration.zero;
      _recording = true;
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!_recording) return;
        _elapsed = DateTime.now().difference(_recordStarted!);
        if (mounted) setState(() {});
      });
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      _starting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _finishRecording({required bool cancelled}) async {
    if (!_recording) return;
    _recording = false;
    _recordTimer?.cancel();
    final started = _recordStarted;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {}
    final seconds = started == null
        ? 0.0
        : DateTime.now().difference(started).inMilliseconds / 1000.0;
    if (mounted) setState(() {});
    if (cancelled || _recordCancelled) {
      _recordPath = null;
      return;
    }
    if (seconds < 1) {
      _toast('说话时间太短');
      _recordPath = null;
      return;
    }
    final finalPath = path ?? _recordPath;
    _recordPath = null;
    if (finalPath == null || finalPath.isEmpty) return;
    widget.onSendVoice(finalPath, seconds);
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pending.isNotEmpty) _pendingStrip(context),
        if (_recording) _recordingHint(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Container(
            decoration: BoxDecoration(
              color: Haiwu.surface(context),
              borderRadius: BorderRadius.circular(24),
              boxShadow: Haiwu.capsuleShadow(context),
            ),
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _roundIcon(
                  context,
                  icon: Icons.add_rounded,
                  onTap: widget.enabled ? widget.onPickFiles : null,
                  tooltip: '发送图片或文件',
                ),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    minLines: 1,
                    maxLines: 4,
                    enabled: widget.enabled && !_recording,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: Haiwu.textPrimary(context),
                    ),
                    decoration: InputDecoration(
                      hintText: _recording ? '正在录音…' : widget.hintText,
                      hintStyle: TextStyle(
                        fontSize: 15,
                        color: Haiwu.textSecondary(context),
                      ),
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                if (widget.showSticker)
                  _roundIcon(
                    context,
                    icon: Icons.emoji_emotions_outlined,
                    onTap: widget.enabled && !_recording
                        ? widget.onOpenStickers
                        : null,
                    tooltip: '表情',
                  ),
                _trailingSlot(context),
                const SizedBox(width: 2),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _roundIcon(
    BuildContext context, {
    required IconData icon,
    VoidCallback? onTap,
    String? tooltip,
  }) {
    final button = InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Icon(
          icon,
          size: 22,
          color: onTap == null
              ? Haiwu.textSecondary(context).withValues(alpha: 0.4)
              : Haiwu.textSecondary(context),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }

  /// 最右槽位：空内容显示 🎤（按住说话），有文字或附件时原地切成品牌青发送键。
  Widget _trailingSlot(BuildContext context) {
    final showSend = _hasContent || widget.pending.isNotEmpty;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      transitionBuilder: (child, animation) => ScaleTransition(
        scale: animation,
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: showSend
          ? GestureDetector(
              key: const ValueKey<String>('send'),
              onTap: widget.enabled ? widget.onSendText : null,
              child: Container(
                width: 38,
                height: 38,
                decoration: const BoxDecoration(
                  color: Haiwu.brand,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.send_rounded,
                  size: 19,
                  color: Colors.white,
                ),
              ),
            )
          : Listener(
              key: const ValueKey<String>('mic'),
              onPointerDown: (event) {
                _recordOrigin = event.position;
                _recordCancelled = false;
                if (widget.enabled) _startRecording();
              },
              onPointerMove: (event) {
                final origin = _recordOrigin;
                if (origin == null) return;
                if (origin.dy - event.position.dy > 60 && !_recordCancelled) {
                  setState(() => _recordCancelled = true);
                }
              },
              onPointerUp: (_) => _finishRecording(cancelled: _recordCancelled),
              onPointerCancel: (_) => _finishRecording(cancelled: true),
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _recording
                      ? Haiwu.brand.withValues(alpha: 0.16)
                      : Colors.transparent,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.mic_none_rounded,
                  size: 21,
                  color: _recording
                      ? Haiwu.accent(context)
                      : Haiwu.textSecondary(context),
                ),
              ),
            ),
    );
  }

  Widget _pendingStrip(BuildContext context) {
    return SizedBox(
      height: 82,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
        itemCount: widget.pending.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = widget.pending[index];
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Haiwu.surface(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Haiwu.divider(context)),
                ),
                clipBehavior: Clip.antiAlias,
                child: item.isImage
                    ? Image.memory(
                        item.bytes,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            Icons.image_outlined,
                            color: Haiwu.textSecondary(context),
                          ),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 20,
                              color: Haiwu.textSecondary(context),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 9,
                                color: Haiwu.textPrimary(context),
                              ),
                            ),
                            Text(
                              formatFileSize(item.bytes.length),
                              style: TextStyle(
                                fontSize: 8,
                                color: Haiwu.textSecondary(context),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              if (item.uploading)
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: ColoredBox(
                      color: Colors.black38,
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            value: item.progress <= 0 ? null : item.progress,
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                right: -5,
                top: -5,
                child: GestureDetector(
                  onTap: () => widget.onRemovePending(item),
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: const Color(0xFF4B5563),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Haiwu.surface(context),
                        width: 1.2,
                      ),
                    ),
                    child: const Icon(Icons.close, size: 11, color: Colors.white),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _recordingHint(BuildContext context) {
    final seconds = _elapsed.inSeconds;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Haiwu.surface(context),
          borderRadius: BorderRadius.circular(14),
          boxShadow: Haiwu.capsuleShadow(context),
        ),
        child: Row(
          children: [
            const Icon(Icons.graphic_eq, size: 16, color: Haiwu.brand),
            const SizedBox(width: 8),
            Text(
              '$seconds"',
              style: TextStyle(
                fontSize: 13,
                color: Haiwu.textPrimary(context),
              ),
            ),
            const Spacer(),
            Text(
              _recordCancelled ? '松开取消' : '松开发送 · 上滑取消',
              style: TextStyle(fontSize: 11, color: Haiwu.textSecondary(context)),
            ),
          ],
        ),
      ),
    );
  }
}
