import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../widgets/message_search_dialog.dart';
import '../widgets/user_avatar.dart';

final RegExp _urlPattern = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
final RegExp _quotePrefixPattern = RegExp(r'^> ([^\n]+)\n\n');

enum _BubbleAction {
  copy,
  reply,
  recall,
}

class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.backend,
    required this.conversation,
  });

  final QingyuBackend backend;
  final Conversation conversation;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ChatPane(
        key: ValueKey<String>(conversation.id),
        backend: backend,
        conversation: conversation,
        showBackButton: true,
      ),
    );
  }
}

/// 可复用聊天面板：手机端全屏使用，桌面端嵌在双栏右侧使用。
class ChatPane extends StatefulWidget {
  const ChatPane({
    super.key,
    required this.backend,
    required this.conversation,
    this.showBackButton = false,
  });

  final QingyuBackend backend;
  final Conversation conversation;
  final bool showBackButton;

  @override
  State<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends State<ChatPane> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};

  StreamSubscription<void>? _subscription;
  Timer? _highlightTimer;
  List<ChatMessage> _messages = const <ChatMessage>[];
  final Map<String, String> _transcripts = <String, String>{};
  final Set<String> _transcribingIds = <String>{};
  bool _loading = true;
  bool _sending = false;
  ChatMessage? _replyTarget;
  int? _highlightedSeq;

  @override
  void initState() {
    super.initState();
    _loadMessages(scrollToBottom: true);
    _subscription = widget.backend.updates.listen((_) {
      _loadMessages(silent: true, scrollToBottom: true);
    });
  }

  @override
  void didUpdateWidget(covariant ChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation.id != widget.conversation.id) {
      _replyTarget = null;
      _highlightedSeq = null;
      _itemKeys.clear();
      _loadMessages(scrollToBottom: true);
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _subscription?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadMessages({
    bool silent = false,
    bool scrollToBottom = false,
  }) async {
    if (!silent) {
      setState(() => _loading = true);
    }
    try {
      final list = await widget.backend.fetchMessages(widget.conversation.id);
      if (!mounted) return;
      final shouldScroll = scrollToBottom || list.length > _messages.length;
      setState(() {
        _messages = list;
        _loading = false;
      });
      if (list.isNotEmpty) {
        unawaited(
          widget.backend.markRoomRead(
            conversationId: widget.conversation.id,
            readSeq: list.last.seq,
          ),
        );
      }
      if (shouldScroll) {
        _scrollToBottom();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('加载消息失败：$e')),
      );
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _openSearch() async {
    final target = await showDialog<ChatMessage>(
      context: context,
      builder: (_) => MessageSearchDialog(messages: _messages),
    );
    if (target == null || !mounted) return;
    _jumpToMessage(target.seq);
  }

  void _jumpToMessage(int seq) {
    setState(() => _highlightedSeq = seq);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _highlightedSeq = null);
      }
    });

    final key = _itemKeys[seq];
    final itemContext = key?.currentContext;
    if (itemContext != null) {
      Scrollable.ensureVisible(
        itemContext,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
        alignment: 0.35,
      );
    }
  }

  Future<void> _send() async {
    final rawText = _inputController.text.trim();
    if (rawText.isEmpty || _sending) return;

    final reply = _replyTarget;
    final payload = reply == null
        ? rawText
        : '> ${reply.senderName}：${reply.content.replaceAll('\n', ' ')}\n\n$rawText';

    setState(() {
      _sending = true;
      _replyTarget = null;
    });
    _inputController.clear();

    try {
      await widget.backend.sendMessage(
        conversationId: widget.conversation.id,
        content: payload,
      );
      await _loadMessages(silent: true, scrollToBottom: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('发送失败：$e')),
      );
    } finally {
      if (mounted) {
        setState(() => _sending = false);
      }
    }
  }

  Future<void> _handleBubbleMenu(ChatMessage msg, Offset? globalPos) async {
    if (msg.recalled) return;

    final isDesktop = switch (Theme.of(context).platform) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS =>
        true,
      _ => false,
    };

    _BubbleAction? action;
    if (isDesktop && globalPos != null) {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (overlay != null) {
        final local = overlay.globalToLocal(globalPos);
        action = await showMenu<_BubbleAction>(
          context: context,
          position: RelativeRect.fromLTRB(
            local.dx,
            local.dy,
            overlay.size.width - local.dx,
            overlay.size.height - local.dy,
          ),
          items: [
            const PopupMenuItem<_BubbleAction>(
              value: _BubbleAction.copy,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.content_copy_rounded, size: 18),
                title: Text('复制文字'),
              ),
            ),
            const PopupMenuItem<_BubbleAction>(
              value: _BubbleAction.reply,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.reply_rounded, size: 18),
                title: Text('引用回复'),
              ),
            ),
            if (msg.isMine)
              const PopupMenuItem<_BubbleAction>(
                value: _BubbleAction.recall,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.undo_rounded, size: 18),
                  title: Text('撤回消息'),
                ),
              ),
          ],
        );
      }
    } else {
      action = await showModalBottomSheet<_BubbleAction>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.content_copy_rounded),
                title: const Text('复制文字'),
                onTap: () => Navigator.of(context).pop(_BubbleAction.copy),
              ),
              ListTile(
                leading: const Icon(Icons.reply_rounded),
                title: const Text('引用回复'),
                onTap: () => Navigator.of(context).pop(_BubbleAction.reply),
              ),
              if (msg.isMine)
                ListTile(
                  leading: const Icon(Icons.undo_rounded),
                  title: const Text('撤回这条消息'),
                  subtitle: Text('保留 seq #${msg.seq} 撤回占位'),
                  onTap: () => Navigator.of(context).pop(_BubbleAction.recall),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    }

    if (action == null || !mounted) return;
    switch (action) {
      case _BubbleAction.copy:
        await Clipboard.setData(ClipboardData(text: msg.content));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已复制到剪贴板')),
        );
      case _BubbleAction.reply:
        setState(() => _replyTarget = msg);
      case _BubbleAction.recall:
        await _recallMessage(msg);
    }
  }

  Future<void> _recallMessage(ChatMessage msg) async {
    if (!msg.isMine || msg.recalled) return;
    try {
      await widget.backend.recallMessage(
        conversationId: widget.conversation.id,
        seq: msg.seq,
      );
      await _loadMessages(silent: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('撤回失败：$e')),
      );
    }
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Column(
      children: [
        AppBar(
          automaticallyImplyLeading: widget.showBackButton,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.conversation.title),
              Text(
                '${widget.conversation.id} · ${_messages.length} 条消息',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '搜索聊天记录',
              onPressed: _messages.isEmpty ? null : _openSearch,
              icon: const Icon(Icons.search_rounded),
            ),
            IconButton(
              tooltip: '刷新消息',
              onPressed: () => _loadMessages(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _messages.isEmpty
                  ? Center(
                      child: Text(
                        '暂无消息，发一句开始聊天吧',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      itemCount: _messages.length,
                      itemBuilder: (context, index) {
                        final msg = _messages[index];
                        final key = _itemKeys.putIfAbsent(
                          msg.seq,
                          GlobalKey.new,
                        );
                        return KeyedSubtree(
                          key: key,
                          child: msg.recalled
                              ? _buildRecalledPlaceholder(theme, colors, msg)
                              : _buildMessageBubble(theme, colors, msg),
                        );
                      },
                    ),
        ),
        if (_replyTarget != null) _buildReplyBar(theme, colors, _replyTarget!),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: _sending ? null : _pickAndSendFile,
                  icon: const Icon(Icons.attach_file_rounded),
                  tooltip: '发送图片或文件',
                ),
                Expanded(
                  child: TextField(
                    controller: _inputController,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: '输入消息…',
                      filled: true,
                      fillColor: colors.surfaceContainerHighest,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                  tooltip: '发送',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickAndSendFile() async {
    if (_sending) return;
    final picked = await FilePicker.pickFiles(withData: true);
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    List<int>? bytes = file.bytes;
    if (bytes == null && file.path != null) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null || bytes.isEmpty) return;

    final name = file.name;
    final lower = name.toLowerCase();
    final isImage = lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
    final kind = isImage ? 'image' : 'file';
    final contentType = lower.endsWith('.png')
        ? 'image/png'
        : lower.endsWith('.webp')
            ? 'image/webp'
            : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
                ? 'image/jpeg'
                : 'application/octet-stream';

    setState(() => _sending = true);
    try {
      final att = await widget.backend.uploadMedia(
        bytes: bytes,
        filename: name,
        kind: kind,
        contentType: contentType,
      );
      await widget.backend.sendMessage(
        conversationId: widget.conversation.id,
        content: _inputController.text.trim(),
        attachments: <MessageAttachment>[att],
      );
      _inputController.clear();
      setState(() => _replyTarget = null);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _transcribeVoice(String mediaId) async {
    if (_transcribingIds.contains(mediaId)) return;
    setState(() => _transcribingIds.add(mediaId));
    try {
      final text = await widget.backend.transcribeMedia(mediaId);
      if (!mounted) return;
      setState(() => _transcripts[mediaId] = text);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) {
        setState(() => _transcribingIds.remove(mediaId));
      }
    }
  }

  void _openImageViewer(String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black87,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4,
                child: Image.network(url),
              ),
            ),
            Positioned(
              top: 36,
              right: 16,
              child: IconButton.filledTonal(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyBar(
    ThemeData theme,
    ColorScheme colors,
    ChatMessage target,
  ) {
    return Container(
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 28,
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '引用 ${target.senderName}：${target.content.replaceAll('\n', ' ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          IconButton(
            tooltip: '取消引用',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _replyTarget = null),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildRecalledPlaceholder(
    ThemeData theme,
    ColorScheme colors,
    ChatMessage msg,
  ) {
    final label = msg.isMine
        ? '你撤回了一条消息（seq #${msg.seq}）'
        : '${msg.senderName} 撤回了一条消息（seq #${msg.seq}）';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBubble(
    ThemeData theme,
    ColorScheme colors,
    ChatMessage msg,
  ) {
    final isMine = msg.isMine;
    final highlighted = _highlightedSeq == msg.seq;
    final bubbleColor =
        isMine ? colors.primaryContainer : colors.surfaceContainerHigh;
    final textColor = isMine ? colors.onPrimaryContainer : colors.onSurface;
    final avatarUrl = widget.backend.resolveMediaUrl(
      msg.senderAvatarUrl ??
          (isMine ? widget.backend.currentProfile?.avatarUrl : null),
    );
    final senderLabel = isMine
        ? (widget.backend.currentProfile?.displayName ?? msg.senderName)
        : msg.senderName;

    final avatar = Padding(
      padding: const EdgeInsets.only(top: 18),
      child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment:
            isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isMine) ...[
            avatar,
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    '$senderLabel · ${_formatTime(msg.createdAt)} · #${msg.seq}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                GestureDetector(
                  onLongPressStart: (details) =>
                      _handleBubbleMenu(msg, details.globalPosition),
                  onSecondaryTapDown: (details) =>
                      _handleBubbleMenu(msg, details.globalPosition),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.68,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: bubbleColor,
                        border: highlighted
                            ? Border.all(color: colors.primary, width: 1.8)
                            : null,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(16),
                          topRight: const Radius.circular(16),
                          bottomLeft: Radius.circular(isMine ? 16 : 4),
                          bottomRight: Radius.circular(isMine ? 4 : 16),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (msg.content.trim().isNotEmpty)
                            _buildFormattedText(theme, colors, msg, textColor),
                          if (msg.attachments.isNotEmpty) ...[
                            if (msg.content.trim().isNotEmpty)
                              const SizedBox(height: 8),
                            ...msg.attachments.map(
                              (att) => _buildAttachmentWidget(
                                theme,
                                colors,
                                att,
                                textColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (isMine) ...[
            const SizedBox(width: 8),
            avatar,
          ],
        ],
      ),
    );
  }

  Widget _buildAttachmentWidget(
    ThemeData theme,
    ColorScheme colors,
    MessageAttachment att,
    Color textColor,
  ) {
    final url = widget.backend.resolveProtectedMediaUrl(att.id);
    if (att.kind == 'image') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: GestureDetector(
          onTap: () => _openImageViewer(url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              url,
              width: 200,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Text(
                '[图片加载失败]',
                style: TextStyle(color: textColor),
              ),
            ),
          ),
        ),
      );
    }

    if (att.kind == 'voice') {
      final sec = (att.duration ?? 1).round().clamp(1, 3600);
      final transcript = _transcripts[att.id];
      final busy = _transcribingIds.contains(att.id);
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.graphic_eq, size: 18, color: textColor),
                const SizedBox(width: 6),
                Text('语音消息 $sec"', style: TextStyle(color: textColor)),
                const SizedBox(width: 10),
                if (transcript == null)
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: textColor,
                    ),
                    onPressed: busy ? null : () => _transcribeVoice(att.id),
                    child: Text(busy ? '转写中...' : '转文字'),
                  ),
              ],
            ),
            if (transcript != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  transcript,
                  style: theme.textTheme.bodySmall?.copyWith(color: textColor),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: () {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.insert_drive_file_outlined, size: 18, color: textColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                att.name ?? '附件 ${att.id}',
                style: TextStyle(
                  color: textColor,
                  decoration: TextDecoration.underline,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFormattedText(
    ThemeData theme,
    ColorScheme colors,
    ChatMessage msg,
    Color textColor,
  ) {
    final quoteMatch = _quotePrefixPattern.firstMatch(msg.content);
    if (quoteMatch == null) {
      return _buildLinkSelectableText(theme, colors, msg, msg.content, textColor);
    }

    final quoteLine = quoteMatch.group(1)!;
    final rest = msg.content.substring(quoteMatch.end);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: colors.primary, width: 2.5),
            ),
          ),
          child: Text(
            quoteLine,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 6),
          _buildLinkSelectableText(theme, colors, msg, rest, textColor),
        ],
      ],
    );
  }

  Widget _buildLinkSelectableText(
    ThemeData theme,
    ColorScheme colors,
    ChatMessage msg,
    String text,
    Color textColor,
  ) {
    final baseStyle = theme.textTheme.bodyMedium?.copyWith(
      color: textColor,
      height: 1.45,
    );
    final linkStyle = baseStyle?.copyWith(
      color: colors.primary,
      decoration: TextDecoration.underline,
      decorationColor: colors.primary,
    );

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _urlPattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final url = match.group(0)!;
      spans.add(
        TextSpan(
          text: url,
          style: linkStyle,
          recognizer: TapGestureRecognizer()
            ..onTap = () {
              final uri = Uri.tryParse(url);
              if (uri != null) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return SelectableText.rich(
      TextSpan(style: baseStyle, children: spans),
      contextMenuBuilder: (context, editableTextState) {
        final items = List<ContextMenuButtonItem>.from(
          editableTextState.contextMenuButtonItems,
        );
        items.add(
          ContextMenuButtonItem(
            label: '引用回复',
            onPressed: () {
              ContextMenuController.removeAny();
              setState(() => _replyTarget = msg);
            },
          ),
        );
        if (msg.isMine && !msg.recalled) {
          items.add(
            ContextMenuButtonItem(
              label: '撤回消息',
              onPressed: () {
                ContextMenuController.removeAny();
                _recallMessage(msg);
              },
            ),
          );
        }
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: editableTextState.contextMenuAnchors,
          buttonItems: items,
        );
      },
    );
  }
}
