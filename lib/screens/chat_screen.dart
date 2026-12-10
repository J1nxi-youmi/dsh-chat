import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/chat_message_list.dart';
import '../widgets/file_message_card.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/markdown_message.dart';
import '../widgets/message_search_dialog.dart';
import '../widgets/user_avatar.dart';
import '../widgets/voice_bubble.dart';

const List<String> _commonEmojis = <String>[
  '😀', '😁', '😂', '🤣', '😊', '😍', '🥰', '😘',
  '😎', '🤔', '😅', '😭', '😤', '😡', '🥳', '🤩',
  '👍', '👎', '👏', '🙏', '🤝', '💪', '🎉', '🔥',
  '❤️', '💚', '✨', '🌟', '🌙', '☕', '🍵', '🐱',
];

enum _BubbleAction { copy, reply, recall, localDelete, save, transcribe }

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
  final ChatScrollController _scrollController = ChatScrollController();

  StreamSubscription<void>? _subscription;
  Timer? _highlightTimer;

  List<ChatMessage> _messages = const <ChatMessage>[];
  Set<String> _hiddenMsgIds = <String>{};
  List<CustomSticker> _stickers = const <CustomSticker>[];
  List<String> _recentStickerIds = const <String>[];
  final Map<String, String> _transcripts = <String, String>{};
  final Set<String> _transcribingIds = <String>{};
  final List<PendingAttachment> _pending = <PendingAttachment>[];

  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  bool _sending = false;
  bool _atBottom = true;
  int _unseen = 0;
  ChatMessage? _replyTarget;
  int? _highlightedSeq;
  int _oldestSeq = 0;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  bool get _isGroup =>
      widget.conversation.type == ConversationType.group;

  bool get _isBotPeer {
    final uid = widget.conversation.peerUid;
    return uid != null && uid >= 90001;
  }

  @override
  void initState() {
    super.initState();
    _initLocalCache();
    _loadMessages(initial: true);
    _subscription = widget.backend.updates.listen((_) {
      _loadMessages(silent: true);
    });
  }

  Future<void> _initLocalCache() async {
    final hidden = await _cache.loadHiddenMessages();
    final stickers = await _cache.loadStickers();
    final transcripts = await _cache.loadTranscripts();
    final recent = await _cache.loadRecentStickers();
    if (!mounted) return;
    setState(() {
      _hiddenMsgIds = hidden;
      _stickers = stickers;
      _recentStickerIds = recent;
      _transcripts.addAll(transcripts);
    });
  }

  @override
  void didUpdateWidget(covariant ChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation.id != widget.conversation.id) {
      _replyTarget = null;
      _highlightedSeq = null;
      _messages = const <ChatMessage>[];
      _unseen = 0;
      _atBottom = true;
      _loadMessages(initial: true);
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _subscription?.cancel();
    _inputController.dispose();
    super.dispose();
  }

  /// 拉最新一页：从 lastSeq 往前取 100 条，保证首屏是最新的而不是最早的。
  Future<void> _loadMessages({bool silent = false, bool initial = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final lastSeq = widget.conversation.lastSeq;
      final since = lastSeq > 100 ? lastSeq - 100 : 0;
      final list = await widget.backend.fetchMessages(
        widget.conversation.id,
        sinceSeq: since,
        limit: 100,
      );
      if (!mounted) return;
      final previousLast =
          _messages.isEmpty ? 0 : _messages.last.seq;
      final hadUnread = _messages.isNotEmpty;
      setState(() {
        _messages = list;
        _loading = false;
        _oldestSeq = list.isEmpty ? 0 : list.first.seq;
        _hasMore = list.isNotEmpty && list.first.seq > 1;
      });
      final newLast = list.isEmpty ? 0 : list.last.seq;
      if (list.isNotEmpty) {
        unawaited(
          widget.backend.markRoomRead(
            conversationId: widget.conversation.id,
            readSeq: list.last.seq,
          ),
        );
      }
      if (initial || (hadUnread && _atBottom)) {
        _scrollController.scrollToBottom(settle: true);
        if (mounted) setState(() => _unseen = 0);
      } else if (newLast > previousLast && !_atBottom) {
        final fresh = list
            .where((m) => m.seq > previousLast && !m.isMine)
            .length;
        if (fresh > 0) setState(() => _unseen += fresh);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('加载消息失败：$e');
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !_hasMore || _oldestSeq <= 1) return;
    _loadingOlder = true;
    try {
      final older = await widget.backend.fetchMessages(
        widget.conversation.id,
        sinceSeq: 0,
        limit: (_oldestSeq - 1).clamp(1, 200),
      );
      if (!mounted) return;
      final merged = <String, ChatMessage>{
        for (final m in older) m.id: m,
        for (final m in _messages) m.id: m,
      }.values.toList()
        ..sort((a, b) => a.seq.compareTo(b.seq));
      setState(() {
        _messages = merged;
        _oldestSeq = merged.isEmpty ? 0 : merged.first.seq;
        _hasMore = merged.isNotEmpty && merged.first.seq > 1;
      });
    } catch (_) {
    } finally {
      _loadingOlder = false;
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  List<ChatMessage> get _visibleMessages =>
      _messages.where((m) => !_hiddenMsgIds.contains(m.id)).toList();

  Future<void> _openSearch() async {
    final target = await showDialog<ChatMessage>(
      context: context,
      builder: (_) => MessageSearchDialog(messages: _visibleMessages),
    );
    if (target == null || !mounted) return;
    _jumpToMessage(target.seq);
  }

  void _jumpToMessage(int seq) {
    final visible = _visibleMessages;
    final index = visible.indexWhere((m) => m.seq == seq);
    if (index < 0) return;
    setState(() => _highlightedSeq = seq);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightedSeq = null);
    });
    // 列表是倒序的：业务索引 index 对应列表索引 length - index。
    _scrollController.jumpToIndex(visible.length - index, alignment: 0.3);
  }

  Future<void> _sendText() async {
    if (_sending) return;
    final text = _inputController.text.trim();
    if (text.isEmpty && _pending.isEmpty) return;
    await _sendMessage(text: text, attachments: null);
  }

  Future<void> _sendMessage({
    required String text,
    List<PendingAttachment>? attachments,
  }) async {
    final queue = attachments ?? List<PendingAttachment>.of(_pending);
    setState(() => _sending = true);
    try {
      final uploaded = <MessageAttachment>[];
      for (final item in queue) {
        var mediaId = item.uploadedMediaId;
        if (mediaId == null) {
          if (mounted) setState(() => item.uploadingNow = true);
          final att = await widget.backend.uploadMedia(
            bytes: item.bytes,
            filename: item.name,
            kind: item.kind,
            contentType: item.contentType,
          );
          mediaId = att.id;
          item.uploadedMediaId = mediaId;
        }
        uploaded.add(MessageAttachment(
          id: mediaId,
          kind: item.kind,
          name: item.name,
          size: item.bytes.length,
        ));
        if (mounted) {
          setState(() {
            item.progress = 1;
            item.uploadingNow = false;
          });
        }
      }
      final reply = _replyTarget;
      final payload = reply == null
          ? text
          : '> ${reply.senderName}：${reply.content.replaceAll('\n', ' ')}\n\n$text';
      await widget.backend.sendMessage(
        conversationId: widget.conversation.id,
        content: payload,
        attachments: uploaded,
      );
      if (!mounted) return;
      _inputController.clear();
      setState(() {
        _replyTarget = null;
        _pending.clear();
      });
      await _loadMessages(silent: true);
      _scrollController.scrollToBottom(settle: true);
      if (mounted) {
        setState(() {
          _unseen = 0;
          _atBottom = true;
        });
      }
    } catch (e) {
      for (final item in queue) {
        item.uploadingNow = false;
      }
      if (!mounted) return;
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendVoice(String path, double seconds) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) {
        _toast('录音为空，没发出去');
        return;
      }
      final att = await widget.backend.uploadMedia(
        bytes: bytes,
        filename: 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
        kind: 'voice',
        contentType: 'audio/mp4',
        duration: seconds,
      );
      await widget.backend.sendMessage(
        conversationId: widget.conversation.id,
        content: _inputController.text.trim(),
        attachments: <MessageAttachment>[att],
      );
      if (!mounted) return;
      _inputController.clear();
      await _loadMessages(silent: true);
      _scrollController.scrollToBottom(settle: true);
      if (mounted) {
        setState(() {
          _unseen = 0;
          _atBottom = true;
        });
      }
    } catch (e) {
      if (!mounted) return;
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickFiles() async {
    if (_sending) return;
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final added = <PendingAttachment>[];
    for (final f in files) {
      final path = f.path;
      if (path == null || path.isEmpty) continue;
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) continue;
      final lower = f.name.toLowerCase();
      final isImage = lower.endsWith('.png') ||
          lower.endsWith('.jpg') ||
          lower.endsWith('.jpeg') ||
          lower.endsWith('.webp') ||
          lower.endsWith('.gif');
      final contentType = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : lower.endsWith('.gif')
                  ? 'image/gif'
                  : (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))
                      ? 'image/jpeg'
                      : 'application/octet-stream';
      added.add(PendingAttachment(
        id: '${DateTime.now().microsecondsSinceEpoch}_${f.name}',
        name: f.name,
        kind: isImage ? 'image' : 'file',
        bytes: bytes,
        contentType: contentType,
      ));
    }
    if (added.isEmpty) return;
    setState(() => _pending.addAll(added));
  }

  Future<void> _handleBubbleMenu(ChatMessage msg) async {
    if (msg.recalled) return;
    final hasImage = msg.attachments.any((a) => a.kind == 'image');
    final hasVoice = msg.attachments.any((a) => a.kind == 'voice');
    final hasFile = msg.attachments.any(
      (a) => a.kind != 'image' && a.kind != 'voice',
    );
    final isDesktop = MediaQuery.sizeOf(context).width >= 760;

    final actions = <(String, IconData, _BubbleAction)>[
      if (msg.content.trim().isNotEmpty)
        ('复制文字', Icons.content_copy_rounded, _BubbleAction.copy),
      if (msg.content.trim().isNotEmpty)
        ('引用回复', Icons.reply_rounded, _BubbleAction.reply),
      if (hasVoice) ('语音转文字', Icons.text_fields_rounded, _BubbleAction.transcribe),
      if (hasImage || hasFile)
        ('保存到本机', Icons.download_rounded, _BubbleAction.save),
      if (msg.isMine && !msg.recalled)
        ('撤回消息', Icons.undo_rounded, _BubbleAction.recall),
      ('仅本地删除', Icons.delete_outline_rounded, _BubbleAction.localDelete),
    ];

    _BubbleAction? action;
    if (isDesktop) {
      final box = context.findRenderObject() as RenderBox?;
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (box != null && overlay != null) {
        final anchor = box.localToGlobal(Offset.zero);
        action = await showMenu<_BubbleAction>(
          context: context,
          position: RelativeRect.fromLTRB(
            anchor.dx + 40,
            anchor.dy + 80,
            anchor.dx + 40,
            anchor.dy + 80,
          ),
          items: [
            for (final item in actions)
              PopupMenuItem<_BubbleAction>(
                value: item.$3,
                child: Text(item.$1),
              ),
          ],
        );
      }
    } else {
      action = await showModalBottomSheet<_BubbleAction>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in actions)
                ListTile(
                  leading: Icon(
                    item.$2,
                    size: 20,
                    color: item.$3 == _BubbleAction.localDelete ||
                            item.$3 == _BubbleAction.recall
                        ? const Color(0xFFE11D48)
                        : null,
                  ),
                  title: Text(
                    item.$1,
                    style: item.$3 == _BubbleAction.localDelete ||
                            item.$3 == _BubbleAction.recall
                        ? const TextStyle(color: Color(0xFFE11D48))
                        : null,
                  ),
                  onTap: () => Navigator.of(ctx).pop(item.$3),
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
        _toast('已复制到剪贴板');
      case _BubbleAction.reply:
        setState(() => _replyTarget = msg);
      case _BubbleAction.transcribe:
        for (final att in msg.attachments.where((a) => a.kind == 'voice')) {
          await _transcribeVoice(att.id);
        }
      case _BubbleAction.save:
        await _saveAttachments(msg);
      case _BubbleAction.recall:
        await _recallMessage(msg);
      case _BubbleAction.localDelete:
        setState(() => _hiddenMsgIds.add(msg.id));
        await _cache.saveHiddenMessages(_hiddenMsgIds);
        _toast('已在本地隐藏该消息');
    }
  }

  Future<void> _saveAttachments(ChatMessage msg) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/qingyu_downloads');
      if (!await folder.exists()) {
        await folder.create(recursive: true);
      }
      var saved = 0;
      for (final att in msg.attachments) {
        final url = widget.backend.resolveProtectedMediaUrl(att.id);
        final client = HttpClient();
        try {
          final request = await client.getUrl(Uri.parse(url));
          final response = await request.close();
          if (response.statusCode != 200) continue;
          final bytes = await consolidateHttpResponse(response);
          final name = att.name ?? 'qingyu_${att.id}';
          final file = File('${folder.path}/$name');
          await file.writeAsBytes(bytes);
          saved++;
        } finally {
          client.close();
        }
      }
      if (saved > 0) {
        _toast('已保存 $saved 个文件到 ${folder.path}');
      } else {
        _toast('保存失败');
      }
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<List<int>> consolidateHttpResponse(HttpClientResponse response) async {
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    return chunks;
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
      _toast('撤回失败：$e');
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
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _transcribingIds.remove(mediaId));
    }
  }

  void _openImageViewer(String url) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.6,
                maxScale: 4,
                child: Image.network(url),
              ),
            ),
            Positioned(
              top: 40,
              right: 16,
              child: IconButton.filledTonal(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
            Positioned(
              bottom: 40,
              left: 0,
              right: 0,
              child: Center(
                child: TextButton.icon(
                  onPressed: () {
                    final uri = Uri.tryParse(url);
                    if (uri != null) {
                      launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('用浏览器打开'),
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openConversationSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(_isGroup ? '群成员与拉人' : '对方资料'),
              onTap: () {
                Navigator.of(ctx).pop();
                if (_isGroup) {
                  _openGroupMembersSheet();
                } else if (widget.conversation.peerUid != null) {
                  _openUserProfileSheet(
                    widget.conversation.peerUid!,
                    fallbackName: widget.conversation.title,
                    fallbackAvatar: widget.conversation.avatarUrl,
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.search_rounded),
              title: const Text('查找聊天内容'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openSearch();
              },
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('清空本地记录'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ids = <String>{..._hiddenMsgIds};
                for (final m in _messages) {
                  ids.add(m.id);
                }
                setState(() => _hiddenMsgIds = ids);
                await _cache.saveHiddenMessages(ids);
                _toast('已清空本机显示的消息');
              },
            ),
            const SizedBox(height: 8),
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
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (user?.role == 'bot') ...[
                              const SizedBox(width: 6),
                              const BotBadge(),
                            ],
                          ],
                        ),
                        Text(
                          'UID: $uid',
                          style: TextStyle(
                            fontSize: 12,
                            color: Haiwu.textSecondary(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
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
                      _toast('好友申请已发送');
                    } catch (e) {
                      _toast(e.toString().replaceFirst('Exception: ', ''));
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
    int tab = 1;
    final searchCtrl = TextEditingController();
    String query = '';

    Widget grid(List<CustomSticker> items, {required bool deletable, required StateSetter setLocal}) {
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: items.length,
        itemBuilder: (_, idx) {
          final s = items[idx];
          final url = widget.backend.resolveProtectedMediaUrl(s.mediaId);
          return InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              Navigator.of(context).pop();
              _sendSticker(s);
            },
            onLongPress: deletable
                ? () async {
                    final next =
                        _stickers.where((item) => item.id != s.id).toList();
                    if (mounted) setState(() => _stickers = next);
                    setLocal(() {});
                    await _cache.saveStickers(next);
                  }
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: Haiwu.surfaceAlt(context),
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 18,
                    color: Haiwu.textSecondary(context),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final recent = <CustomSticker>[
            for (final id in _recentStickerIds)
              ..._stickers.where((s) => s.id == id),
          ];
          final mine = _stickers.where((s) {
            if (query.trim().isEmpty) return true;
            return s.name.toLowerCase().contains(query.trim().toLowerCase());
          }).toList();

          return SafeArea(
            child: SizedBox(
              height: 380,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                    child: Row(
                      children: [
                        for (final item in <(int, String)>[(0, '常用 Emoji'), (1, '最近'), (2, '我的表情')])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(item.$2),
                              selected: tab == item.$1,
                              onSelected: (_) => setLocal(() => tab = item.$1),
                            ),
                          ),
                        const Spacer(),
                        if (tab == 2)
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
                              if (bytes.isEmpty ||
                                  bytes.length > 5 * 1024 * 1024) {
                                _toast('图片太大，换张小一点的');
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
                                  id:
                                      '${DateTime.now().millisecondsSinceEpoch}',
                                  mediaId: att.id,
                                  name: f.name,
                                  createdAt:
                                      DateTime.now().millisecondsSinceEpoch,
                                );
                                final next = <CustomSticker>[item, ..._stickers];
                                if (mounted) setState(() => _stickers = next);
                                setLocal(() {});
                                await _cache.saveStickers(next);
                              } catch (e) {
                                _toast(e
                                    .toString()
                                    .replaceFirst('Exception: ', ''));
                              }
                            },
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('添加'),
                          ),
                      ],
                    ),
                  ),
                  if (tab == 2)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: QingyuSearchField(
                        controller: searchCtrl,
                        hintText: '搜索我的表情',
                        onChanged: (v) => setLocal(() => query = v),
                      ),
                    ),
                  Expanded(
                    child: tab == 0
                        ? GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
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
                                  final text = _inputController.text;
                                  _inputController.value = TextEditingValue(
                                    text: '$text$e',
                                    selection: TextSelection.collapsed(
                                      offset: text.length + e.length,
                                    ),
                                  );
                                },
                                child: Center(
                                  child: Text(
                                    e,
                                    style: const TextStyle(fontSize: 22),
                                  ),
                                ),
                              );
                            },
                          )
                        : tab == 1
                            ? (recent.isEmpty
                                ? const EmptyHint(
                                    icon: Icons.history_rounded,
                                    text: '还没发过表情，去「我的表情」挑一个',
                                  )
                                : grid(recent, deletable: false, setLocal: setLocal))
                            : (mine.isEmpty
                                ? const EmptyHint(
                                    icon: Icons.emoji_emotions_outlined,
                                    text: '还没有自定义表情，点右上角「添加」',
                                  )
                                : grid(mine, deletable: true, setLocal: setLocal)),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    searchCtrl.dispose();
  }

  Future<void> _sendSticker(CustomSticker s) async {
    final nextRecent = <String>[
      s.id,
      ..._recentStickerIds.where((id) => id != s.id),
    ];
    if (nextRecent.length > 24) {
      nextRecent.removeRange(24, nextRecent.length);
    }
    if (mounted) setState(() => _recentStickerIds = nextRecent);
    await _cache.saveRecentStickers(nextRecent);
    try {
      await widget.backend.sendMessage(
        conversationId: widget.conversation.id,
        content: '',
        attachments: <MessageAttachment>[
          MessageAttachment(id: s.mediaId, kind: 'image', name: s.name),
        ],
      );
      await _loadMessages(silent: true);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleMessages;
    return Container(
      color: Haiwu.canvas(context),
      child: Column(
        children: [
          _buildHeader(context),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : ChatMessageList(
                          controller: _scrollController,
                          itemCount: visible.length,
                          onLoadMore: _loadOlder,
                          onAtBottomChanged: (value) {
                            if (!mounted) return;
                            setState(() {
                              _atBottom = value;
                              if (value) _unseen = 0;
                            });
                          },
                          emptyBuilder: (_) => const EmptyHint(
                            icon: Icons.chat_bubble_outline_rounded,
                            text: '还没有消息，发一句开场吧',
                          ),
                          itemBuilder: (context, index) =>
                              _buildItem(context, visible, index),
                        ),
                ),
                if (!_atBottom)
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: _buildBackToBottom(),
                  ),
              ],
            ),
          ),
          if (_replyTarget != null) _buildReplyBar(context, _replyTarget!),
          SafeArea(
            top: false,
            child: ChatInputBar(
              controller: _inputController,
              enabled: !_sending,
              pending: _pending,
              onSendText: _sendText,
              onSendVoice: _sendVoice,
              onPickFiles: _pickFiles,
              onOpenStickers: _openStickerSheet,
              onRemovePending: (item) =>
                  setState(() => _pending.remove(item)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final conv = widget.conversation;
    final avatarUrl = widget.backend.resolveMediaUrl(conv.avatarUrl);
    return Container(
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        border: Border(
          bottom: BorderSide(color: Haiwu.divider(context), width: 0.5),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: widget.showBackButton ? 52 : 56,
          child: Row(
            children: [
              if (widget.showBackButton)
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                  tooltip: '返回',
                ),
              const SizedBox(width: 4),
              QingyuAvatar(
                imageUrl: avatarUrl,
                size: 32,
                isGroup: _isGroup,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _openConversationSheet,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              conv.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: Haiwu.textPrimary(context),
                              ),
                            ),
                          ),
                          if (_isBotPeer) ...[
                            const SizedBox(width: 6),
                            const BotBadge(),
                          ],
                        ],
                      ),
                      Text(
                        _isBotPeer ? 'DSH · 在线' : (_isGroup ? '群聊' : '私聊'),
                        style: TextStyle(
                          fontSize: 11,
                          color: Haiwu.textSecondary(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '搜索聊天记录',
                onPressed: _openSearch,
                icon: Icon(
                  Icons.search_rounded,
                  size: 21,
                  color: Haiwu.textSecondary(context),
                ),
              ),
              IconButton(
                tooltip: '会话详情',
                onPressed: _openConversationSheet,
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 22,
                  color: Haiwu.textSecondary(context),
                ),
              ),
              const SizedBox(width: 2),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBackToBottom() {
    final hasUnseen = _unseen > 0;
    final label = _unseen > 99 ? '99+' : '$_unseen';
    return GestureDetector(
      onTap: () {
        _scrollController.scrollToBottom(settle: true);
        setState(() => _unseen = 0);
      },
      child: Container(
        height: hasUnseen ? 34 : 40,
        padding: EdgeInsets.symmetric(horizontal: hasUnseen ? 12 : 0),
        constraints: BoxConstraints(minWidth: hasUnseen ? 0 : 40),
        decoration: BoxDecoration(
          color: Haiwu.surface(context),
          borderRadius: BorderRadius.circular(20),
          boxShadow: Haiwu.capsuleShadow(context),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.arrow_downward_rounded,
              size: 18,
              color: Haiwu.accent(context),
            ),
            if (hasUnseen) ...[
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Haiwu.accent(context),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildReplyBar(BuildContext context, ChatMessage target) {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 26,
            decoration: BoxDecoration(
              color: Haiwu.brand,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '引用 ${target.senderName}：${target.content.replaceAll('\n', ' ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: Haiwu.textSecondary(context),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _replyTarget = null),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    List<ChatMessage> visible,
    int index,
  ) {
    final msg = visible[index];
    final prev = index > 0 ? visible[index - 1] : null;
    final showTime = prev == null ||
        msg.createdAt.difference(prev.createdAt) >= const Duration(minutes: 5) ||
        !_sameDay(msg.createdAt, prev.createdAt);

    final row = msg.recalled
        ? _buildRecalled(msg)
        : _buildBubble(context, msg);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTime) TimeCapsule(label: formatCapsuleTime(msg.createdAt)),
        row,
      ],
    );
  }

  bool _sameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  Widget _buildRecalled(ChatMessage msg) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Text(
          msg.isMine
              ? '你撤回了一条消息'
              : '${msg.senderName} 撤回了一条消息',
          style: TextStyle(
            fontSize: 11,
            color: Haiwu.textSecondary(context),
          ),
        ),
      ),
    );
  }

  Widget _buildBubble(BuildContext context, ChatMessage msg) {
    final mine = msg.isMine;
    final highlighted = _highlightedSeq == msg.seq;
    final textColor =
        mine ? Haiwu.mineText(context) : Haiwu.textPrimary(context);
    final uid = int.tryParse(msg.senderId);
    final avatarUrl = widget.backend.resolveMediaUrl(
      msg.senderAvatarUrl ??
          (mine ? widget.backend.currentProfile?.avatarUrl : null),
    );
    final showName = !mine && _isGroup;
    // 纯文件消息：卡片自带白底，不再套一层气泡。
    final onlyFiles = msg.content.trim().isEmpty &&
        msg.attachments.isNotEmpty &&
        msg.attachments.every((a) => a.kind != 'image' && a.kind != 'voice');

    final avatar = GestureDetector(
      onTap: uid == null
          ? null
          : () => _openUserProfileSheet(
                uid,
                fallbackName: msg.senderName,
                fallbackAvatar: msg.senderAvatarUrl,
              ),
      child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
    );

    return GestureDetector(
      onLongPress: () => _handleBubbleMenu(msg),
      onSecondaryTap: () => _handleBubbleMenu(msg),
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment:
              mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine) ...[avatar, const SizedBox(width: 8)],
            Flexible(
              child: Column(
                crossAxisAlignment:
                    mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (showName)
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 2),
                      child: Text(
                        msg.senderName,
                        style: TextStyle(
                          fontSize: 11,
                          color: Haiwu.textSecondary(context),
                        ),
                      ),
                    ),
                  Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.72,
                    ),
                    padding: onlyFiles
                        ? EdgeInsets.zero
                        : const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                    decoration: onlyFiles && !highlighted
                        ? null
                        : BoxDecoration(
                            color: onlyFiles
                                ? Colors.transparent
                                : (mine
                                    ? Haiwu.mineBubble(context)
                                    : Haiwu.otherBubble(context)),
                            borderRadius: onlyFiles
                                ? BorderRadius.circular(12)
                                : BorderRadius.only(
                                    // 小圆角贴着头像那一侧，头像在行的顶部。
                                    topLeft: Radius.circular(mine ? 16 : 5),
                                    topRight: Radius.circular(mine ? 5 : 16),
                                    bottomLeft: const Radius.circular(16),
                                    bottomRight: const Radius.circular(16),
                                  ),
                            border: highlighted
                                ? Border.all(
                                    color: Haiwu.accent(context), width: 1.6)
                                : (!mine && !onlyFiles
                                    ? Border.all(
                                        color: Haiwu.divider(context),
                                        width: 0.6,
                                      )
                                    : null),
                          ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (msg.content.trim().isNotEmpty)
                          MarkdownMessage(
                            text: msg.content,
                            color: textColor,
                          ),
                        for (final att in msg.attachments)
                          Padding(
                            padding: EdgeInsets.only(
                              top: msg.content.trim().isEmpty ? 0 : 6,
                            ),
                            child: _buildAttachment(msg, att, textColor),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (mine) ...[const SizedBox(width: 8), avatar],
          ],
        ),
      ),
    );
  }

  Widget _buildAttachment(
    ChatMessage msg,
    MessageAttachment att,
    Color textColor,
  ) {
    final url = widget.backend.resolveProtectedMediaUrl(att.id);
    switch (att.kind) {
      case 'image':
        return GestureDetector(
          onTap: () => _openImageViewer(url),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              url,
              width: 200,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 160,
                height: 60,
                alignment: Alignment.center,
                child: Text(
                  '图片加载失败',
                  style: TextStyle(fontSize: 12, color: textColor),
                ),
              ),
            ),
          ),
        );
      case 'voice':
        return VoiceBubble(
          mediaId: att.id,
          url: url,
          seconds: att.duration ?? 1,
          mine: msg.isMine,
          transcript: _transcripts[att.id],
          transcribing: _transcribingIds.contains(att.id),
          onTranscribe: () => _transcribeVoice(att.id),
        );
      default:
        return FileMessageCard(
          name: att.name ?? '附件',
          size: att.size,
          progress: null,
          onTap: () {
            final uri = Uri.tryParse(url);
            if (uri != null) {
              launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
        );
    }
  }
}
