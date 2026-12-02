import 'dart:async';

import '../models/models.dart';
import 'qingyu_backend.dart';

/// 本地模拟后端：零服务器即可安装 APK 验收 UI、深浅色与中文字体渲染。
class MockQingyuBackend implements QingyuBackend {
  MockQingyuBackend() : _serverInfo = ServerInfo.mock() {
    _seedInitialData();
  }

  static const String dmAssistantId = 'dm:10001_90001';
  static const String groupTestId = 'group:100001';
  static const String defaultMockUid = '10001';

  final ServerInfo _serverInfo;
  final StreamController<void> _updatesController =
      StreamController<void>.broadcast();
  final List<Timer> _pendingTimers = <Timer>[];

  AuthSession? _session;
  final Map<String, Conversation> _conversations = <String, Conversation>{};
  final Map<String, List<ChatMessage>> _messagesByConv =
      <String, List<ChatMessage>>{};

  @override
  ServerInfo get serverInfo => _serverInfo;

  @override
  AuthSession? get currentSession => _session;

  @override
  Stream<void> get updates => _updatesController.stream;

  void _seedInitialData() {
    final now = DateTime.now();

    final dmMessages = <ChatMessage>[
      ChatMessage(
        id: 'mock_dm_1',
        conversationId: dmAssistantId,
        seq: 1,
        senderId: '90001',
        senderName: 'DSH 助手',
        content: '欢迎体验青屿（Qingyu IM）Flutter 预览版！当前运行在本地模拟后端，无需连接真实服务器即可验证界面与中文渲染。',
        createdAt: now.subtract(const Duration(minutes: 6)),
        isMine: false,
      ),
      ChatMessage(
        id: 'mock_dm_2',
        conversationId: dmAssistantId,
        seq: 2,
        senderId: '90001',
        senderName: 'DSH 助手',
        content: '你可以直接发消息给我测试自动回复，也可以长按自己发送的消息体验「撤回占位（保持 seq 连续）」以及选中复制文本。',
        createdAt: now.subtract(const Duration(minutes: 5)),
        isMine: false,
      ),
    ];

    final groupMessages = <ChatMessage>[
      ChatMessage(
        id: 'mock_grp_1',
        conversationId: groupTestId,
        seq: 1,
        senderId: '10002',
        senderName: '林屿',
        content: '大家好，这里是青屿测试群（group:100001），用于验证群聊排版与字体清晰度。',
        createdAt: now.subtract(const Duration(minutes: 18)),
        isMine: false,
      ),
      ChatMessage(
        id: 'mock_grp_2',
        conversationId: groupTestId,
        seq: 2,
        senderId: '10003',
        senderName: '沈清',
        content: 'Material 3 跟随系统深浅色切换看起来很舒服，中英文混排和数字标点也可以一起测一下：v1.0.0 / 2026-12-02。',
        createdAt: now.subtract(const Duration(minutes: 12)),
        isMine: false,
      ),
      ChatMessage(
        id: 'mock_grp_3',
        conversationId: groupTestId,
        seq: 3,
        senderId: defaultMockUid,
        senderName: '我 ($defaultMockUid)',
        content: '收到！这条消息长按后可以测试撤回，撤回后 #3 占位会保留，后续消息 seq 仍从 #4 连续递增。',
        createdAt: now.subtract(const Duration(minutes: 8)),
        isMine: true,
      ),
    ];

    _messagesByConv[dmAssistantId] = dmMessages;
    _messagesByConv[groupTestId] = groupMessages;

    _conversations[dmAssistantId] = Conversation(
      id: dmAssistantId,
      title: 'DSH 助手',
      type: ConversationType.dm,
      subtitle: '私聊 · $dmAssistantId',
      lastMessagePreview: dmMessages.last.content,
      lastMessageAt: dmMessages.last.createdAt,
      unreadCount: 1,
    );

    _conversations[groupTestId] = Conversation(
      id: groupTestId,
      title: '测试群',
      type: ConversationType.group,
      subtitle: '群聊 · $groupTestId',
      lastMessagePreview: groupMessages.last.content,
      lastMessageAt: groupMessages.last.createdAt,
      unreadCount: 0,
    );
  }

  @override
  Future<AuthSession> login({
    required String uid,
    required String password,
  }) async {
    final normalizedUid = uid.trim().isEmpty ? defaultMockUid : uid.trim();
    _session = AuthSession(
      host: _serverInfo.host,
      uid: normalizedUid,
      token: 'mock_token_${normalizedUid}_${DateTime.now().millisecondsSinceEpoch}',
      displayName: '模拟用户 $normalizedUid',
    );
    _notify();
    return _session!;
  }

  @override
  Future<void> restoreSession(AuthSession session) async {
    _session = session;
    _notify();
  }

  @override
  Future<void> logout() async {
    _session = null;
    _notify();
  }

  @override
  Future<List<Conversation>> fetchConversations() async {
    final list = _conversations.values.toList()
      ..sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
    return list;
  }

  @override
  Future<List<ChatMessage>> fetchMessages(String conversationId) async {
    final conv = _conversations[conversationId];
    if (conv != null && conv.unreadCount > 0) {
      _conversations[conversationId] = conv.copyWith(unreadCount: 0);
      _notify();
    }
    return List<ChatMessage>.unmodifiable(
      _messagesByConv[conversationId] ?? const <ChatMessage>[],
    );
  }

  @override
  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String content,
  }) async {
    final text = content.trim();
    if (text.isEmpty) {
      throw ArgumentError('消息内容不能为空');
    }

    final list = _messagesByConv.putIfAbsent(
      conversationId,
      () => <ChatMessage>[],
    );
    final nextSeq = list.isEmpty ? 1 : list.last.seq + 1;
    final myUid = _session?.uid ?? defaultMockUid;
    final now = DateTime.now();

    final msg = ChatMessage(
      id: 'mock_${conversationId}_$nextSeq',
      conversationId: conversationId,
      seq: nextSeq,
      senderId: myUid,
      senderName: '我 ($myUid)',
      content: text,
      createdAt: now,
      isMine: true,
    );
    list.add(msg);

    final conv = _conversations[conversationId];
    if (conv != null) {
      _conversations[conversationId] = conv.copyWith(
        lastMessagePreview: text,
        lastMessageAt: now,
        unreadCount: 0,
      );
    }
    _notify();

    if (conversationId == dmAssistantId) {
      _scheduleAssistantReply(text);
    }

    return msg;
  }

  void _scheduleAssistantReply(String userText) {
    final timer = Timer(const Duration(milliseconds: 600), () {
      if (_updatesController.isClosed) return;
      final list = _messagesByConv[dmAssistantId];
      if (list == null) return;

      final nextSeq = list.isEmpty ? 1 : list.last.seq + 1;
      final now = DateTime.now();
      final replyText = _buildAssistantReply(userText, nextSeq);

      list.add(
        ChatMessage(
          id: 'mock_${dmAssistantId}_$nextSeq',
          conversationId: dmAssistantId,
          seq: nextSeq,
          senderId: '90001',
          senderName: 'DSH 助手',
          content: replyText,
          createdAt: now,
          isMine: false,
        ),
      );

      final conv = _conversations[dmAssistantId];
      if (conv != null) {
        _conversations[dmAssistantId] = conv.copyWith(
          lastMessagePreview: replyText,
          lastMessageAt: now,
        );
      }
      _notify();
    });
    _pendingTimers.add(timer);
  }

  String _buildAssistantReply(String userText, int seq) {
    if (userText.contains('撤回')) {
      return '收到（seq #$seq）：长按你发出的消息即可撤回，撤回后会保留占位记录，不会破坏 seq 连续性。';
    }
    if (userText.contains('字体') || userText.contains('渲染')) {
      return '字体渲染自检（seq #$seq）：青屿 IM · 简体中文 / English 1234567890 / 标点「，。！？：；」。你可以长按选中这段文字复制。';
    }
    return 'DSH 助手自动回复（seq #$seq）：已收到「$userText」。当前为本地模拟模式，一切状态均在内存中运行。';
  }

  @override
  Future<ChatMessage> recallMessage({
    required String conversationId,
    required int seq,
  }) async {
    final list = _messagesByConv[conversationId];
    if (list == null) {
      throw StateError('会话不存在：$conversationId');
    }

    final index = list.indexWhere((m) => m.seq == seq);
    if (index == -1) {
      throw StateError('未找到 seq=$seq 的消息');
    }

    final target = list[index];
    if (!target.isMine) {
      throw StateError('只能撤回自己发送的消息');
    }
    if (target.recalled) {
      return target;
    }

    // 保留原位置与 seq，不删除元素，确保 seq 严格连续
    final recalledMsg = target.copyWith(
      recalled: true,
      recalledBy: _session?.uid ?? defaultMockUid,
      recalledAt: DateTime.now(),
    );
    list[index] = recalledMsg;

    final conv = _conversations[conversationId];
    if (conv != null && index == list.length - 1) {
      _conversations[conversationId] = conv.copyWith(
        lastMessagePreview: '你撤回了一条消息',
      );
    }

    _notify();
    return recalledMsg;
  }

  void _notify() {
    if (!_updatesController.isClosed) {
      _updatesController.add(null);
    }
  }

  @override
  void dispose() {
    for (final t in _pendingTimers) {
      t.cancel();
    }
    _pendingTimers.clear();
    _updatesController.close();
  }
}
