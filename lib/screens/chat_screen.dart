import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/file_actions.dart';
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
import 'group_detail_screen.dart';
import 'user_profile_screen.dart';

const List<String> _commonEmojis = <String>[
  '😀', '😁', '😂', '🤣', '😊', '😍', '🥰', '😘',
  '😎', '🤔', '😅', '😭', '😤', '😡', '🥳', '🤩',
  '👍', '👎', '👏', '🙏', '🤝', '💪', '🎉', '🔥',
  '❤️', '💚', '✨', '🌟', '🌙', '☕', '🍵', '🐱',
];

enum _BubbleAction { copy, selectText, reply, recall, localDelete, copyMedia, save, transcribe }

enum _OutboxStatus { sending, failed }

class _OutboxMessage {
  _OutboxMessage({
    required this.localId,
    required this.text,
    required this.createdAt,
    this.pendingAttachments = const <PendingAttachment>[],
    this.uploadedAttachments = const <MessageAttachment>[],
    this.voicePath,
    this.voiceSeconds,
  });

  final String localId;
  final String text;
  final DateTime createdAt;
  final List<PendingAttachment> pendingAttachments;
  List<MessageAttachment> uploadedAttachments;
  final String? voicePath;
  final double? voiceSeconds;
  _OutboxStatus status = _OutboxStatus.sending;

  ChatMessage toDisplayMessage({
    required String conversationId,
    required String senderId,
    required String senderName,
    String? senderAvatarUrl,
  }) {
    final List<MessageAttachment> atts;
    if (uploadedAttachments.isNotEmpty) {
      atts = uploadedAttachments;
    } else if (pendingAttachments.isNotEmpty) {
      atts = pendingAttachments
          .map(
            (p) => MessageAttachment(
              id: p.uploadedMediaId ?? 'local_${p.id}',
              kind: p.kind,
              name: p.name,
              size: p.bytes.length,
            ),
          )
          .toList();
    } else if (voicePath != null) {
      atts = <MessageAttachment>[
        MessageAttachment(
          id: 'local_voice_$localId',
          kind: 'voice',
          duration: voiceSeconds ?? 1,
        ),
      ];
    } else {
      atts = const <MessageAttachment>[];
    }
    return ChatMessage(
      id: localId,
      conversationId: conversationId,
      seq: 0,
      senderId: senderId,
      senderName: senderName,
      senderAvatarUrl: senderAvatarUrl,
      content: text,
      createdAt: createdAt,
      isMine: true,
      attachments: atts,
    );
  }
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

  static void clearOutboxCache() {
    _ChatPaneState._globalOutbox.clear();
  }

  @override
  State<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends State<ChatPane> {
  static const int _maxImageBytes = 10 * 1024 * 1024;
  static const int _maxFileBytes = 100 * 1024 * 1024;

  static final Map<String, List<_OutboxMessage>> _globalOutbox =
      <String, List<_OutboxMessage>>{};
  static final StreamController<String> _outboxChanges =
      StreamController<String>.broadcast();

  final TextEditingController _inputController = TextEditingController();
  final ChatScrollController _scrollController = ChatScrollController();

  StreamSubscription<void>? _subscription;
  StreamSubscription<String>? _outboxSub;
  Timer? _highlightTimer;

  List<ChatMessage> _messages = const <ChatMessage>[];
  List<RoomMember> _groupMembers = const <RoomMember>[];
  Set<String> _hiddenMsgIds = <String>{};
  List<CustomSticker> _stickers = const <CustomSticker>[];
  List<String> _recentStickerIds = const <String>[];
  final Map<String, String> _transcripts = <String, String>{};
  final Set<String> _transcribingIds = <String>{};
  final List<PendingAttachment> _pending = <PendingAttachment>[];

  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  bool _atBottom = true;
  int _unseen = 0;
  String? _loadError;
  String? _overrideTitle;
  String? _overrideAvatarUrl;
  int? _mentionStart;
  String _mentionQuery = '';
  ChatMessage? _replyTarget;
  int? _highlightedSeq;
  int _oldestSeq = 0;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  String get _currentUid =>
      widget.backend.currentSession?.uid ??
      widget.backend.currentProfile?.uid ??
      '';

  String get _roomKey =>
      '${widget.backend.serverInfo.host.toLowerCase()}|$_currentUid|${widget.conversation.id}';

  List<_OutboxMessage> get _outbox =>
      _globalOutbox.putIfAbsent(_roomKey, () => <_OutboxMessage>[]);

  bool get _isGroup =>
      widget.conversation.type == ConversationType.group;

  bool get _isBotPeer {
    final uid = widget.conversation.peerUid;
    return uid != null && uid >= 90001;
  }

  void _onRemarksChanged() {
    if (mounted) setState(() {});
  }

  String get _headerTitle {
    final base = _overrideTitle ?? widget.conversation.title;
    if (_isGroup) {
      return _cache.resolveGroupDisplayName(
        _currentUid,
        widget.conversation.id,
        base,
      );
    }
    final peerUid = widget.conversation.peerUid;
    if (peerUid != null) {
      return _cache.resolveUserDisplayName(_currentUid, '$peerUid', base);
    }
    return base;
  }

  String _resolveSenderName(String senderId, String originalName) {
    if (_isGroup && senderId == _currentUid) {
      return _cache.getGroupSelfNickname(_currentUid, widget.conversation.id) ??
          originalName;
    }
    return _cache.resolveUserDisplayName(_currentUid, senderId, originalName);
  }

  @override
  void initState() {
    super.initState();
    HostLocalCache.remarksVersion.addListener(_onRemarksChanged);
    _inputController.addListener(_onInputChanged);
    _hydrateRoomSync();
    _initLocalCache();
    _loadMessages(silent: _messages.isNotEmpty, initial: true);
    if (_isGroup) unawaited(_loadGroupMembers());
    _subscription = widget.backend.updates.listen((_) {
      _loadMessages(silent: true);
    });
    _outboxSub = _outboxChanges.stream.listen((changedKey) {
      if (!mounted || changedKey != _roomKey) return;
      final mem = _cache.getMemoryMessages(_currentUid, widget.conversation.id);
      setState(() {
        if (mem != null && mem.isNotEmpty) {
          _messages = mem;
          _oldestSeq = mem.first.seq;
          _hasMore = mem.first.seq > 1;
        }
      });
    });
  }

  void _hydrateRoomSync() {
    final mem = _cache.getMemoryMessages(_currentUid, widget.conversation.id);
    if (mem != null && mem.isNotEmpty) {
      _messages = mem;
      _loading = false;
      _loadError = null;
      _oldestSeq = mem.first.seq;
      _hasMore = mem.first.seq > 1;
    } else {
      _messages = const <ChatMessage>[];
      _loading = true;
      _loadError = null;
      _oldestSeq = 0;
      _hasMore = false;
    }
    if (_isGroup) {
      final cachedMembers =
          _cache.getMemoryRoomMembers(widget.conversation.id);
      if (cachedMembers != null && cachedMembers.isNotEmpty) {
        _groupMembers = cachedMembers;
      }
    }
  }

  Future<void> _initRoomDiskCache() async {
    if (_messages.isNotEmpty) return;
    final roomId = widget.conversation.id;
    final disk = await _cache.loadCachedMessages(_currentUid, roomId);
    if (!mounted || widget.conversation.id != roomId) return;
    if (disk.isNotEmpty && _messages.isEmpty) {
      setState(() {
        _messages = disk;
        _loading = false;
        _loadError = null;
        _oldestSeq = disk.first.seq;
        _hasMore = disk.first.seq > 1;
      });
    }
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
    await _initRoomDiskCache();
  }

  @override
  void didUpdateWidget(covariant ChatPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation.id != widget.conversation.id) {
      _overrideTitle = null;
      _overrideAvatarUrl = null;
      _replyTarget = null;
      _highlightedSeq = null;
      _mentionStart = null;
      _mentionQuery = '';
      _groupMembers = const <RoomMember>[];
      _unseen = 0;
      _atBottom = true;
      _hydrateRoomSync();
      unawaited(_initRoomDiskCache());
      _loadMessages(silent: _messages.isNotEmpty, initial: true);
      if (_isGroup) unawaited(_loadGroupMembers());
    }
  }

  @override
  void dispose() {
    HostLocalCache.remarksVersion.removeListener(_onRemarksChanged);
    _inputController.removeListener(_onInputChanged);
    _highlightTimer?.cancel();
    _subscription?.cancel();
    _outboxSub?.cancel();
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _loadGroupMembers() async {
    if (!_isGroup) return;
    final roomId = widget.conversation.id;
    if (_groupMembers.isEmpty) {
      final disk = await _cache.loadCachedRoomMembers(roomId);
      if (mounted && widget.conversation.id == roomId && disk.isNotEmpty) {
        setState(() => _groupMembers = disk);
      }
    }
    try {
      final list = await widget.backend.fetchRoomMembers(roomId);
      unawaited(_cache.saveCachedRoomMembers(roomId, list));
      if (!mounted || widget.conversation.id != roomId) return;
      setState(() => _groupMembers = list);
    } catch (_) {}
  }

  void _onInputChanged() {
    if (!_isGroup) {
      if (_mentionStart != null && mounted) {
        setState(() {
          _mentionStart = null;
          _mentionQuery = '';
        });
      }
      return;
    }
    final value = _inputController.value;
    final text = value.text;
    final offset = value.selection.baseOffset;
    int? foundStart;
    String foundQuery = '';
    if (offset > 0 && offset <= text.length) {
      for (int i = offset - 1; i >= 0; i--) {
        final ch = text[i];
        if (ch == ' ' || ch == '\n' || ch == '\t') break;
        if (ch == '@') {
          if (i == 0 ||
              text[i - 1] == ' ' ||
              text[i - 1] == '\n' ||
              text[i - 1] == '\t') {
            foundStart = i;
            foundQuery = text.substring(i + 1, offset);
          }
          break;
        }
      }
    }
    if (foundStart != _mentionStart || foundQuery != _mentionQuery) {
      if (foundStart != null && _groupMembers.isEmpty) {
        unawaited(_loadGroupMembers());
      }
      if (mounted) {
        setState(() {
          _mentionStart = foundStart;
          _mentionQuery = foundQuery;
        });
      }
    }
  }

  List<RoomMember> get _mentionCandidates {
    final q = _mentionQuery.trim().toLowerCase();
    final filtered = _groupMembers.where((m) {
      if (m.uid.toString() == _currentUid) return false;
      if (q.isEmpty) return true;
      final display = _resolveSenderName('${m.uid}', m.nickname).toLowerCase();
      return display.contains(q) ||
          m.nickname.toLowerCase().contains(q) ||
          m.uid.toString().contains(q);
    }).toList();
    filtered.sort((a, b) {
      final aBot = a.userRole == 'bot' || a.uid >= 90001 ? 0 : 1;
      final bBot = b.userRole == 'bot' || b.uid >= 90001 ? 0 : 1;
      if (aBot != bBot) return aBot.compareTo(bBot);
      return 0;
    });
    return filtered;
  }

  void _insertMention(RoomMember member) {
    final start = _mentionStart;
    final value = _inputController.value;
    final text = value.text;
    final end = value.selection.baseOffset.clamp(0, text.length);
    final insert = '@${member.nickname} ';
    final String nextText;
    final int nextOffset;
    if (start != null && start >= 0 && start <= end) {
      nextText = text.replaceRange(start, end, insert);
      nextOffset = start + insert.length;
    } else {
      nextText = '$text$insert';
      nextOffset = nextText.length;
    }
    _inputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    if (mounted) {
      setState(() {
        _mentionStart = null;
        _mentionQuery = '';
      });
    }
  }

  void _appendMentionByName(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final value = _inputController.value;
    final text = value.text;
    final offset = value.selection.baseOffset >= 0 &&
            value.selection.baseOffset <= text.length
        ? value.selection.baseOffset
        : text.length;
    final prefix = offset > 0 && text[offset - 1] != ' ' ? ' ' : '';
    final insert = '$prefix@$clean ';
    final nextText = text.replaceRange(offset, offset, insert);
    _inputController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: offset + insert.length),
    );
  }

  /// 本地优先增量同步：有缓存时不转圈；无缓存首进时带超时兜底，失败可重试；绝不二次回弹。
  Future<void> _loadMessages({bool silent = false, bool initial = false}) async {
    final roomId = widget.conversation.id;
    final hadCacheBefore = _messages.isNotEmpty;
    if (!silent && !hadCacheBefore) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final lastSeq = widget.conversation.lastSeq;
      final since = lastSeq > 100 ? lastSeq - 100 : 0;
      final list = await widget.backend
          .fetchMessages(roomId, sinceSeq: since, limit: 100)
          .timeout(const Duration(seconds: 12));
      if (!mounted || widget.conversation.id != roomId) return;

      final previousLast = _messages.isEmpty ? 0 : _messages.last.seq;
      final mergedMap = <String, ChatMessage>{
        for (final m in _messages)
          if (list.isEmpty || m.seq < list.first.seq) m.id: m,
        for (final m in list) m.id: m,
      };
      final merged = mergedMap.values.toList()
        ..sort((a, b) => a.seq.compareTo(b.seq));

      setState(() {
        _messages = merged;
        _loading = false;
        _loadError = null;
        _oldestSeq = merged.isEmpty ? 0 : merged.first.seq;
        _hasMore = merged.isNotEmpty && merged.first.seq > 1;
      });

      unawaited(_cache.saveCachedMessages(_currentUid, roomId, merged));

      final newLast = merged.isEmpty ? 0 : merged.last.seq;
      if (merged.isNotEmpty) {
        unawaited(
          widget.backend.markRoomRead(
            conversationId: roomId,
            readSeq: merged.last.seq,
          ),
        );
      }

      if (initial && !hadCacheBefore && merged.isNotEmpty) {
        _scrollController.scrollToBottom();
        if (mounted) setState(() => _unseen = 0);
      } else if (newLast > previousLast && !_atBottom) {
        final fresh = merged
            .where((m) => m.seq > previousLast && !m.isMine)
            .length;
        if (fresh > 0 && mounted) setState(() => _unseen += fresh);
      }
    } catch (e) {
      if (!mounted || widget.conversation.id != roomId) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (_messages.isEmpty) {
        setState(() => _loadError = msg);
      } else if (!silent) {
        _toast('加载消息失败：$msg');
      }
    } finally {
      if (mounted && _loading) {
        setState(() => _loading = false);
      }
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
    final text = _inputController.text.trim();
    if (text.isEmpty && _pending.isEmpty) return;
    await _sendMessage(text: text, attachments: null);
  }

  Future<void> _sendMessage({
    required String text,
    List<PendingAttachment>? attachments,
  }) async {
    final queue = attachments ?? List<PendingAttachment>.of(_pending);
    final reply = _replyTarget;
    final payload = reply == null
        ? text
        : '> ${reply.senderName}：${reply.content.replaceAll('\n', ' ')}\n\n$text';

    final outboxItem = _OutboxMessage(
      localId: 'local_${DateTime.now().microsecondsSinceEpoch}',
      text: payload,
      createdAt: DateTime.now(),
      pendingAttachments: queue,
    );

    // 同一帧乐观上屏 + 单次回底，绝不等服务端回包。
    _inputController.clear();
    setState(() {
      _replyTarget = null;
      _pending.clear();
      _outbox.add(outboxItem);
      _unseen = 0;
      _atBottom = true;
    });
    _scrollController.scrollToBottom();

    await _deliverOutboxItem(outboxItem);
  }

  Future<void> _deliverOutboxItem(_OutboxMessage item) async {
    final backend = widget.backend;
    final cache = _cache;
    final uid = _currentUid;
    final roomId = widget.conversation.id;
    final roomKey = _roomKey;
    try {
      List<MessageAttachment> uploaded =
          List<MessageAttachment>.of(item.uploadedAttachments);

      if (item.voicePath != null && uploaded.isEmpty) {
        final bytes = await File(item.voicePath!).readAsBytes();
        if (bytes.isEmpty) {
          throw Exception('录音为空，没发出去');
        }
        final att = await backend.uploadMedia(
          bytes: bytes,
          filename: 'voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
          kind: 'voice',
          contentType: 'audio/mp4',
          duration: item.voiceSeconds ?? 1,
        );
        uploaded = <MessageAttachment>[att];
        item.uploadedAttachments = uploaded;
      } else if (item.pendingAttachments.isNotEmpty) {
        final list = <MessageAttachment>[];
        for (final p in item.pendingAttachments) {
          var mediaId = p.uploadedMediaId;
          if (mediaId == null) {
            final att = await backend.uploadMedia(
              bytes: p.bytes,
              filename: p.name,
              kind: p.kind,
              contentType: p.contentType,
            );
            mediaId = att.id;
            p.uploadedMediaId = mediaId;
          }
          list.add(MessageAttachment(
            id: mediaId,
            kind: p.kind,
            name: p.name,
            size: p.bytes.length,
          ));
        }
        uploaded = list;
        item.uploadedAttachments = uploaded;
      }

      final sent = await backend.sendMessage(
        conversationId: roomId,
        content: item.text,
        attachments: uploaded,
      );

      // 即使中途退出聊天页，也要完成全局发件箱移除与缓存落盘，确保再进来不丢消息。
      _globalOutbox[roomKey]?.removeWhere((o) => o.localId == item.localId);
      final base = cache.getMemoryMessages(uid, roomId) ??
          (mounted && widget.conversation.id == roomId
              ? _messages
              : const <ChatMessage>[]);
      final mergedMap = <String, ChatMessage>{
        for (final m in base) m.id: m,
        sent.id: sent,
      };
      final merged = mergedMap.values.toList()
        ..sort((a, b) => a.seq.compareTo(b.seq));
      unawaited(cache.saveCachedMessages(uid, roomId, merged));
      _outboxChanges.add(roomKey);
    } catch (e) {
      item.status = _OutboxStatus.failed;
      _outboxChanges.add(roomKey);
      if (mounted && widget.conversation.id == roomId) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _retryOutboxItem(_OutboxMessage item) async {
    if (item.status == _OutboxStatus.sending) return;
    setState(() => item.status = _OutboxStatus.sending);
    await _deliverOutboxItem(item);
  }

  Future<void> _sendVoice(String path, double seconds) async {
    final text = _inputController.text.trim();
    final outboxItem = _OutboxMessage(
      localId: 'local_voice_${DateTime.now().microsecondsSinceEpoch}',
      text: text,
      createdAt: DateTime.now(),
      voicePath: path,
      voiceSeconds: seconds,
    );
    _inputController.clear();
    setState(() {
      _outbox.add(outboxItem);
      _unseen = 0;
      _atBottom = true;
    });
    _scrollController.scrollToBottom();
    await _deliverOutboxItem(outboxItem);
  }

  Future<void> _pickFiles() async {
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
      final limit = isImage ? _maxImageBytes : _maxFileBytes;
      if (bytes.length > limit) {
        _toast(
          '${f.name} 超过大小限制（最大 ${isImage ? 10 : 100}MB）',
        );
        continue;
      }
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
        ('选择部分文字', Icons.select_all_rounded, _BubbleAction.selectText),
      if (msg.content.trim().isNotEmpty)
        ('引用回复', Icons.reply_rounded, _BubbleAction.reply),
      if (hasVoice) ('语音转文字', Icons.text_fields_rounded, _BubbleAction.transcribe),
      if (hasImage || hasFile)
        ('复制', Icons.copy_all_rounded, _BubbleAction.copyMedia),
      if (hasImage || hasFile)
        ('保存', Icons.download_rounded, _BubbleAction.save),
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
      case _BubbleAction.selectText:
        await _openSelectTextSheet(msg.content);
      case _BubbleAction.reply:
        setState(() => _replyTarget = msg);
      case _BubbleAction.transcribe:
        for (final att in msg.attachments.where((a) => a.kind == 'voice')) {
          await _transcribeVoice(att.id);
        }
      case _BubbleAction.copyMedia:
        await _copyAttachment(msg);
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

  Future<void> _openSelectTextSheet(String text) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '自由选择文字',
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: text));
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _toast('已复制全文');
                    },
                    child: const Text('复制全文'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.5,
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    text,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.55,
                      color: Haiwu.textPrimary(ctx),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  MessageAttachment? _primaryAttachment(ChatMessage msg) {
    for (final att in msg.attachments) {
      if (att.kind != 'voice') return att;
    }
    return null;
  }

  Future<void> _copyAttachment(ChatMessage msg) async {
    final att = _primaryAttachment(msg);
    if (att == null) return;
    try {
      final result = await ChatFileActions.copy(
        widget.backend.resolveProtectedMediaUrl(att.id),
        isImage: att.kind == 'image',
        name: att.name ?? 'attachment',
      );
      _toast(result);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _saveAttachments(ChatMessage msg) async {
    final att = _primaryAttachment(msg);
    if (att == null) return;
    try {
      final result = await ChatFileActions.save(
        widget.backend.resolveProtectedMediaUrl(att.id),
        att.name ?? 'attachment',
        att.mime,
      );
      _toast(result);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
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

  void _openImageViewer(String url, {String? name, String? mime}) {
    var saving = false;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => Navigator.of(ctx).pop(),
                  child: Center(
                    child: InteractiveViewer(
                      minScale: 0.6,
                      maxScale: 4,
                      child: Image.network(
                        url,
                        fit: BoxFit.contain,
                        loadingBuilder: (_, child, progress) {
                          if (progress == null) return child;
                          return const Center(
                            child: CircularProgressIndicator(
                              color: Colors.white70,
                              strokeWidth: 2.2,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.paddingOf(ctx).top + 12,
                right: 16,
                child: IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.16),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.close_rounded, size: 22),
                  tooltip: '关闭',
                ),
              ),
              Positioned(
                bottom: MediaQuery.paddingOf(ctx).bottom + 28,
                left: 0,
                right: 0,
                child: Center(
                  child: FilledButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            setModalState(() => saving = true);
                            try {
                              final fallbackName = (name != null &&
                                      name.trim().isNotEmpty)
                                  ? name.trim()
                                  : 'qingyu_${DateTime.now().millisecondsSinceEpoch}.jpg';
                              final result = await ChatFileActions.save(
                                url,
                                fallbackName,
                                mime ?? 'image/jpeg',
                              );
                              _toast(result);
                            } catch (e) {
                              _toast(e.toString().replaceFirst('Exception: ', ''));
                            } finally {
                              if (ctx.mounted) {
                                setModalState(() => saving = false);
                              }
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                      disabledBackgroundColor:
                          Colors.white.withValues(alpha: 0.10),
                      disabledForegroundColor: Colors.white70,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: saving
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                    label: Text(saving ? '正在保存...' : '保存图片'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _clearLocalHistory() async {
    final ids = <String>{..._hiddenMsgIds};
    for (final m in _messages) {
      ids.add(m.id);
    }
    if (mounted) setState(() => _hiddenMsgIds = ids);
    await _cache.saveHiddenMessages(ids);
    _toast('已清空本机显示的消息');
  }

  Future<void> _openConversationSheet() async {
    if (_isGroup) {
      final result = await Navigator.of(context).push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (_) => GroupDetailScreen(
            backend: widget.backend,
            conversation: widget.conversation.copyWith(
              title: _overrideTitle ?? widget.conversation.title,
              avatarUrl: _overrideAvatarUrl ?? widget.conversation.avatarUrl,
            ),
            initialMembers: _groupMembers,
            onSearchMessages: _openSearch,
            onClearLocalHistory: _clearLocalHistory,
            onTitleUpdated: (next) {
              if (mounted) setState(() => _overrideTitle = next);
            },
            onAvatarUpdated: (next) {
              if (mounted) setState(() => _overrideAvatarUrl = next);
            },
          ),
        ),
      );
      if (result == 'left' && mounted && widget.showBackButton) {
        Navigator.of(context).pop();
      }
      return;
    }

    final peerUid = widget.conversation.peerUid;
    if (peerUid != null) {
      final deleted = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(
          builder: (_) => UserProfileScreen(
            backend: widget.backend,
            uid: peerUid,
            fallbackName: _overrideTitle ?? widget.conversation.title,
            fallbackAvatar: widget.conversation.avatarUrl,
            onSearchMessages: _openSearch,
            onClearLocalHistory: _clearLocalHistory,
          ),
        ),
      );
      if (deleted == true && mounted && widget.showBackButton) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _openUserProfileSheet(
    int uid, {
    String? fallbackName,
    String? fallbackAvatar,
  }) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          backend: widget.backend,
          uid: uid,
          fallbackName: fallbackName,
          fallbackAvatar: fallbackAvatar,
        ),
      ),
    );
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
                    padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final item in <(int, String)>[
                                  (0, 'Emoji'),
                                  (1, '最近'),
                                  (2, '我的表情'),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      showCheckmark: false,
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      labelPadding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      label: Text(
                                        item.$2,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      selected: tab == item.$1,
                                      onSelected: (_) =>
                                          setLocal(() => tab = item.$1),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (tab == 2) ...[
                          const SizedBox(width: 6),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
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
                                  bytes.length > 10 * 1024 * 1024) {
                                _toast('图片不能超过 10MB，请换一张');
                                return;
                              }
                              final lower = f.name.toLowerCase();
                              final ct = lower.endsWith('.png')
                                  ? 'image/png'
                                  : lower.endsWith('.gif')
                                      ? 'image/gif'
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
                            icon: const Icon(Icons.add_rounded, size: 17),
                            label: const Text(
                              '添加',
                              style: TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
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
    final outboxItem = _OutboxMessage(
      localId: 'local_sticker_${DateTime.now().microsecondsSinceEpoch}',
      text: '',
      createdAt: DateTime.now(),
      uploadedAttachments: <MessageAttachment>[
        MessageAttachment(id: s.mediaId, kind: 'image', name: s.name),
      ],
    );
    if (mounted) {
      setState(() {
        _recentStickerIds = nextRecent;
        _outbox.add(outboxItem);
        _unseen = 0;
        _atBottom = true;
      });
    }
    _scrollController.scrollToBottom();
    unawaited(_cache.saveRecentStickers(nextRecent));
    await _deliverOutboxItem(outboxItem);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleMessages;
    final totalCount = visible.length + _outbox.length;
    return Container(
      color: Haiwu.canvas(context),
      child: Column(
        children: [
          _buildHeader(context),
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: _loading && totalCount == 0
                      ? const Center(child: CircularProgressIndicator())
                      : _loadError != null && totalCount == 0
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.wifi_off_rounded,
                                      size: 40,
                                      color: Haiwu.textSecondary(context),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      '加载失败：$_loadError',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Haiwu.textSecondary(context),
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    FilledButton.icon(
                                      onPressed: () =>
                                          _loadMessages(initial: true),
                                      icon: const Icon(Icons.refresh_rounded,
                                          size: 18),
                                      label: const Text('加载失败，点击重试'),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ChatMessageList(
                              controller: _scrollController,
                              itemCount: totalCount,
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
                              itemBuilder: (context, index) {
                                if (index < visible.length) {
                                  return _buildItem(context, visible, index);
                                }
                                return _buildOutboxItem(
                                  context,
                                  _outbox[index - visible.length],
                                );
                              },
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
          if (_isGroup && _mentionStart != null) _buildMentionPicker(context),
          if (_replyTarget != null) _buildReplyBar(context, _replyTarget!),
          SafeArea(
            top: false,
            child: ChatInputBar(
              controller: _inputController,
              enabled: true,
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
    final avatarUrl =
        widget.backend.resolveMediaUrl(_overrideAvatarUrl ?? conv.avatarUrl);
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
                              _headerTitle,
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
                        _isBotPeer
                            ? '机器人 · 在线'
                            : (_isGroup
                                ? (_groupMembers.isNotEmpty
                                    ? '群聊 · ${_groupMembers.length} 人'
                                    : '群聊')
                                : '私聊'),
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

  Widget _buildMentionPicker(BuildContext context) {
    final candidates = _mentionCandidates;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      constraints: const BoxConstraints(maxHeight: 210),
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Haiwu.divider(context), width: 0.6),
        boxShadow: Haiwu.capsuleShadow(context),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 6, 4),
            child: Row(
              children: [
                Text(
                  '选择提醒的人',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Haiwu.textSecondary(context),
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() {
                    _mentionStart = null;
                    _mentionQuery = '';
                  }),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: Haiwu.textSecondary(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(height: 0.5, color: Haiwu.divider(context)),
          if (candidates.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                '没有匹配的群成员',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Haiwu.textSecondary(context),
                ),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: candidates.length,
                separatorBuilder: (_, _) => Padding(
                  padding: const EdgeInsets.only(left: 54),
                  child: Container(height: 0.5, color: Haiwu.divider(context)),
                ),
                itemBuilder: (_, idx) {
                  final m = candidates[idx];
                  final isBot = m.userRole == 'bot' || m.uid >= 90001;
                  final display = _resolveSenderName('${m.uid}', m.nickname);
                  return InkWell(
                    onTap: () => _insertMention(m),
                    child: SizedBox(
                      height: 46,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            QingyuAvatar(
                              imageUrl:
                                  widget.backend.resolveMediaUrl(m.avatarUrl),
                              size: 30,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      display == m.nickname
                                          ? m.nickname
                                          : '$display (${m.nickname})',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Haiwu.textPrimary(context),
                                      ),
                                    ),
                                  ),
                                  if (isBot) ...[
                                    const SizedBox(width: 6),
                                    const BotBadge(dense: true),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${m.uid}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Haiwu.textSecondary(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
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
              '引用 ${_resolveSenderName(target.senderId, target.senderName)}：${target.content.replaceAll('\n', ' ')}',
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
              : '${_resolveSenderName(msg.senderId, msg.senderName)} 撤回了一条消息',
          style: TextStyle(
            fontSize: 11,
            color: Haiwu.textSecondary(context),
          ),
        ),
      ),
    );
  }

  Widget _buildOutboxItem(BuildContext context, _OutboxMessage item) {
    final profile = widget.backend.currentProfile;
    final session = widget.backend.currentSession;
    final msg = item.toDisplayMessage(
      conversationId: widget.conversation.id,
      senderId: _currentUid,
      senderName: profile?.displayName ?? session?.displayName ?? _currentUid,
      senderAvatarUrl: profile?.avatarUrl ?? session?.avatarUrl,
    );
    return _buildBubble(
      context,
      msg,
      outbox: item,
    );
  }

  Widget _buildBubble(
    BuildContext context,
    ChatMessage msg, {
    _OutboxMessage? outbox,
  }) {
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
      onLongPress: (_isGroup && !mine)
          ? () => _appendMentionByName(msg.senderName)
          : null,
      child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
    );

    return GestureDetector(
      onLongPress: outbox == null ? () => _handleBubbleMenu(msg) : null,
      onSecondaryTap: outbox == null ? () => _handleBubbleMenu(msg) : null,
      behavior: HitTestBehavior.translucent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment:
              mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine) ...[avatar, const SizedBox(width: 8)],
            if (mine && outbox != null)
              Padding(
                padding: const EdgeInsets.only(right: 6, top: 8),
                child: outbox.status == _OutboxStatus.failed
                    ? GestureDetector(
                        onTap: () => _retryOutboxItem(outbox),
                        child: const Tooltip(
                          message: '发送失败，点击重发',
                          child: Icon(
                            Icons.error_rounded,
                            size: 18,
                            color: Color(0xFFE11D48),
                          ),
                        ),
                      )
                    : SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: Haiwu.textSecondary(context),
                        ),
                      ),
              ),
            Flexible(
              child: Column(
                crossAxisAlignment:
                    mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (showName)
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 2),
                      child: Text(
                        _resolveSenderName(msg.senderId, msg.senderName),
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
                            child: _buildAttachment(
                              msg,
                              att,
                              textColor,
                              outbox: outbox,
                            ),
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
    Color textColor, {
    _OutboxMessage? outbox,
  }) {
    if (att.id.startsWith('local_') && outbox != null) {
      if (att.kind == 'image') {
        final rawId = att.id.substring('local_'.length);
        for (final p in outbox.pendingAttachments) {
          if (p.id == rawId) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                p.bytes,
                width: 200,
                fit: BoxFit.cover,
              ),
            );
          }
        }
      }
      if (att.kind == 'voice') {
        final secs = (att.duration ?? 1).round().clamp(1, 999);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.graphic_eq_rounded, size: 18, color: textColor),
            const SizedBox(width: 6),
            Text('语音 $secs"', style: TextStyle(fontSize: 13, color: textColor)),
          ],
        );
      }
      return FileMessageCard(
        name: att.name ?? '附件',
        size: att.size,
        progress: outbox.status == _OutboxStatus.sending ? -1 : null,
      );
    }
    final url = widget.backend.resolveProtectedMediaUrl(att.id);
    switch (att.kind) {
      case 'image':
        return GestureDetector(
          onTap: () => _openImageViewer(
            url,
            name: att.name,
            mime: att.mime,
          ),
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
