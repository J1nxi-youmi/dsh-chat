import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../widgets/message_search_dialog.dart';
import '../widgets/user_avatar.dart';

final RegExp _urlPattern = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
final RegExp _quotePrefixPattern = RegExp(r'^> ([^\n]+)\n\n');

const List<String> _commonEmojis = <String>[
  '😀', '😁', '😂', '🤣', '😊', '😍', '🥰', '😘',
  '😎', '🤔', '😅', '😭', '😤', '😡', '🥳', '🤩',
  '👍', '👎', '👏', '🙏', '🤝', '💪', '🎉', '🔥',
  '❤️', '💚', '✨', '🌟', '🌙', '☕', '🍵', '🐱',
];

enum _BubbleAction {
  copy,
  reply,
  recall,
  localDelete,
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
  Set<String> _hiddenMsgIds = <String>{};
  List<CustomSticker> _stickers = const <CustomSticker>[];
  final Map<String, String> _transcripts = <String, String>{};
  final Set<String> _transcribingIds = <String>{};
  bool _loading = true;
  bool _sending = false;
  ChatMessage? _replyTarget;
  int? _highlightedSeq;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  @override
  void initState() {
    super.initState();
    _initLocalCache();
    _loadMessages(scrollToBottom: true);
    _subscription = widget.backend.updates.listen((_) {
      _loadMessages(silent: true, scrollToBottom: true);
    });
  }

  Future<void> _initLocalCache() async {
    final hidden = await _cache.loadHiddenMessages();
    final stickers = await _cache.loadStickers();
    final transcripts = await _cache.loadTranscripts();
    if (!mounted) return;
    setState(() {
      _hiddenMsgIds = hidden;
      _stickers = stickers;
      _transcripts.addAll(transcripts);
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
            const PopupMenuItem<_BubbleAction>(
              value: _BubbleAction.localDelete,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.delete_outline, size: 18),
                title: Text('仅本地删除'),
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
              ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  '仅本地删除',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () =>
                    Navigator.of(context).pop(_BubbleAction.localDelete),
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
      case _BubbleAction.localDelete:
        setState(() => _hiddenMsgIds.add(msg.id));
        await _cache.saveHiddenMessages(_hiddenMsgIds);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已在本地隐藏该消息')),
        );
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

    final visibleMessages =
        _messages.where((m) => !_hiddenMsgIds.contains(m.id)).toList();

    return Column(
      children: [
        AppBar(
          automaticallyImplyLeading: widget.showBackButton,
          title: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              if (widget.conversation.type == ConversationType.group) {
                _openGroupMembersSheet();
              } else if (widget.conversation.peerUid != null) {
                _openUserProfileSheet(
                  widget.conversation.peerUid!,
                  fallbackName: widget.conversation.title,
                  fallbackAvatar: widget.conversation.avatarUrl,
                );
              }
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.conversation.title),
                Text(
                  '${widget.conversation.id} · ${visibleMessages.length} 条消息',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (widget.conversation.type == ConversationType.group)
              IconButton(
                tooltip: '群成员与拉人',
                onPressed: _openGroupMembersSheet,
                icon: const Icon(Icons.groups_outlined),
              ),
            IconButton(
              tooltip: '搜索聊天记录',
              onPressed: visibleMessages.isEmpty ? null : _openSearch,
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
              : visibleMessages.isEmpty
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
                      itemCount: visibleMessages.length,
                      itemBuilder: (context, index) {
                        final msg = visibleMessages[index];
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
                  onPressed: _sending ? null : _openStickerSheet,
                  icon: const Icon(Icons.emoji_emotions_outlined),
                  tooltip: '表情与自定义表情包',
                ),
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
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final file = files.first;
    final filePath = file.path;
    if (filePath == null || filePath.isEmpty) return;
    final bytes = await File(filePath).readAsBytes();
    if (bytes.isEmpty) return;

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
      await _cache.saveTranscripts(_transcripts);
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

  Future<void> _openUserProfileSheet(
    int uid, {
    String? fallbackName,
    String? fallbackAvatar,
  }) async {
    UserProfile? user;
    try {
      user = await widget.backend.searchUser(uid);
    } catch (_) {}
    if (!mounted) return;
    final myUid = int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;
    final name = user?.displayName ?? fallbackName ?? 'UID $uid';
    final avatar = user?.avatarUrl ?? fallbackAvatar;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  QingyuAvatar(
                    imageUrl: widget.backend.resolveMediaUrl(avatar),
                    size: 56,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: Theme.of(ctx)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text('UID: $uid · ${user?.role ?? 'member'}'),
                      ],
                    ),
                  ),
                ],
              ),
              if (user?.createdAt != null) ...[
                const SizedBox(height: 12),
                Text(
                  '注册时间：${user!.createdAt!.toLocal()}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
              if (uid != myUid &&
                  user != null &&
                  user.role != 'bot' &&
                  user.friendshipStatus != 'accepted') ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () async {
                    try {
                      await widget.backend.sendFriendRequest(uid);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('好友申请已发送')),
                      );
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            e.toString().replaceFirst('Exception: ', ''),
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.person_add_outlined),
                  label: const Text('加好友'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openGroupMembersSheet() async {
    List<RoomMember> members = const <RoomMember>[];
    bool initialized = false;
    final addCtrl = TextEditingController();
    final myUid = int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          if (!initialized) {
            initialized = true;
            widget.backend.fetchRoomMembers(widget.conversation.id).then((list) {
              if (ctx.mounted) setLocal(() => members = list);
            }).catchError((_) {});
          }
          String myRole = widget.conversation.myRole;
          for (final m in members) {
            if (m.uid == myUid) myRole = m.role;
          }
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                8,
                20,
                20 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.conversation.title} · 群成员（${members.length}）',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: members.length,
                      itemBuilder: (_, idx) {
                        final m = members[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: QingyuAvatar(
                            imageUrl:
                                widget.backend.resolveMediaUrl(m.avatarUrl),
                            size: 34,
                          ),
                          title: Text('${m.nickname} (${m.role})'),
                          subtitle: Text('UID: ${m.uid}'),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            _openUserProfileSheet(
                              m.uid,
                              fallbackName: m.nickname,
                              fallbackAvatar: m.avatarUrl,
                            );
                          },
                          trailing: (myRole == 'owner' || myRole == 'admin') &&
                                  m.uid != myUid &&
                                  m.role != 'owner'
                              ? TextButton(
                                  onPressed: () async {
                                    try {
                                      await widget.backend.removeGroupMember(
                                          widget.conversation.id, m.uid);
                                      final updated = await widget.backend
                                          .fetchRoomMembers(
                                              widget.conversation.id);
                                      if (ctx.mounted) {
                                        setLocal(() => members = updated);
                                      }
                                    } catch (_) {}
                                  },
                                  child: const Text('移出'),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: addCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '输入 UID 添加成员进群',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final uid = int.tryParse(addCtrl.text.trim());
                          if (uid == null || uid <= 0) return;
                          try {
                            final updated = await widget.backend
                                .addGroupMembers(
                                    widget.conversation.id, <int>[uid]);
                            addCtrl.clear();
                            if (ctx.mounted) setLocal(() => members = updated);
                          } catch (_) {}
                        },
                        child: const Text('添加'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    addCtrl.dispose();
  }

  Future<void> _openStickerSheet() async {
    int tab = 0;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: SizedBox(
            height: 320,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('常用 Emoji'),
                        selected: tab == 0,
                        onSelected: (_) => setLocal(() => tab = 0),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text('我的表情 (${_stickers.length})'),
                        selected: tab == 1,
                        onSelected: (_) => setLocal(() => tab = 1),
                      ),
                      const Spacer(),
                      if (tab == 1)
                        TextButton.icon(
                          onPressed: () async {
                            final files = await FilePicker.pickFiles(
                              type: FileType.image,
                            );
                            if (files.isEmpty) return;
                            final f = files.first;
                            final path = f.path;
                            if (path == null || path.isEmpty) return;
                            final bytes = await File(path).readAsBytes();
                            if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
                              return;
                            }
                            final lower = f.name.toLowerCase();
                            final ct = lower.endsWith('.png')
                                ? 'image/png'
                                : lower.endsWith('.webp')
                                    ? 'image/webp'
                                    : 'image/jpeg';
                            try {
                              final att = await widget.backend.uploadMedia(
                                bytes: bytes,
                                filename: f.name,
                                kind: 'image',
                                contentType: ct,
                              );
                              final item = CustomSticker(
                                id: '${DateTime.now().millisecondsSinceEpoch}',
                                mediaId: att.id,
                                name: f.name,
                                createdAt:
                                    DateTime.now().millisecondsSinceEpoch,
                              );
                              final next = <CustomSticker>[item, ..._stickers];
                              if (mounted) setState(() => _stickers = next);
                              if (ctx.mounted) setLocal(() {});
                              await _cache.saveStickers(next);
                            } catch (_) {}
                          },
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('添加'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: tab == 0
                      ? GridView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 8,
                            mainAxisSpacing: 4,
                            crossAxisSpacing: 4,
                          ),
                          itemCount: _commonEmojis.length,
                          itemBuilder: (_, idx) {
                            final e = _commonEmojis[idx];
                            return InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                _inputController.text =
                                    '${_inputController.text}$e';
                                _inputController.selection =
                                    TextSelection.fromPosition(
                                  TextPosition(
                                    offset: _inputController.text.length,
                                  ),
                                );
                              },
                              child: Center(
                                child: Text(e, style: const TextStyle(fontSize: 22)),
                              ),
                            );
                          },
                        )
                      : _stickers.isEmpty
                          ? const Center(child: Text('暂无自定义表情，点右上角「添加」上传图片'))
                          : GridView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 4,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                              ),
                              itemCount: _stickers.length,
                              itemBuilder: (_, idx) {
                                final s = _stickers[idx];
                                final url = widget.backend
                                    .resolveProtectedMediaUrl(s.mediaId);
                                return InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () async {
                                    Navigator.of(ctx).pop();
                                    await widget.backend.sendMessage(
                                      conversationId: widget.conversation.id,
                                      content: '',
                                      attachments: <MessageAttachment>[
                                        MessageAttachment(
                                          id: s.mediaId,
                                          kind: 'image',
                                          name: s.name,
                                        ),
                                      ],
                                    );
                                  },
                                  onLongPress: () async {
                                    final next = _stickers
                                        .where((item) => item.id != s.id)
                                        .toList();
                                    if (mounted) setState(() => _stickers = next);
                                    if (ctx.mounted) setLocal(() {});
                                    await _cache.saveStickers(next);
                                  },
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.network(url, fit: BoxFit.cover),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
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

    final senderUidInt = int.tryParse(msg.senderId);
    final avatar = Padding(
      padding: const EdgeInsets.only(top: 18),
      child: GestureDetector(
        onTap: senderUidInt == null
            ? null
            : () => _openUserProfileSheet(
                  senderUidInt,
                  fallbackName: senderLabel,
                  fallbackAvatar: msg.senderAvatarUrl,
                ),
        child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
      ),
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
