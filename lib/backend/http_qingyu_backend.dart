import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import 'qingyu_backend.dart';

/// 纯青屿协议 HTTP 后端实现。
class HttpQingyuBackend implements QingyuBackend {
  HttpQingyuBackend({
    required ServerInfo serverInfo,
    http.Client? client,
  })  : _serverInfo = serverInfo,
        _client = client ?? http.Client();

  static const Duration _timeout = Duration(seconds: 10);

  final ServerInfo _serverInfo;
  final http.Client _client;
  final StreamController<void> _updatesController =
      StreamController<void>.broadcast();

  AuthSession? _session;

  @override
  ServerInfo get serverInfo => _serverInfo;

  @override
  AuthSession? get currentSession => _session;

  @override
  Stream<void> get updates => _updatesController.stream;

  Uri _endpoint(String path) {
    final base = _serverInfo.apiUri.toString().replaceAll(RegExp(r'/$'), '');
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$cleanPath');
  }

  Map<String, String> _headers({bool withAuth = true}) {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'Accept': 'application/json',
    };
    if (withAuth && _session != null) {
      headers['Authorization'] = 'Bearer ${_session!.token}';
    }
    return headers;
  }

  @override
  Future<AuthSession> login({
    required String uid,
    required String password,
  }) async {
    final resp = await _client
        .post(
          _endpoint('/auth/login'),
          headers: _headers(withAuth: false),
          body: jsonEncode(<String, dynamic>{
            'uid': uid.trim(),
            'password': password,
          }),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception('登录失败（HTTP ${resp.statusCode}）');
    }

    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final token = (data['token'] ?? '').toString();
    final resolvedUid = (data['uid'] ?? uid).toString();
    final displayName =
        (data['display_name'] ?? data['name'] ?? resolvedUid).toString();

    if (token.isEmpty) {
      throw Exception('服务器未返回有效登录凭证');
    }

    _session = AuthSession(
      host: _serverInfo.host,
      uid: resolvedUid,
      token: token,
      displayName: displayName,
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
    final resp = await _client
        .get(_endpoint('/conversations'), headers: _headers())
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception('拉取会话列表失败（HTTP ${resp.statusCode}）');
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final rawList = decoded is List
        ? decoded
        : (decoded is Map<String, dynamic> && decoded['items'] is List
            ? decoded['items'] as List
            : const <dynamic>[]);

    return rawList.whereType<Map<String, dynamic>>().map((item) {
      final id = (item['id'] ?? '').toString();
      final type = id.startsWith('group:') || item['type'] == 'group'
          ? ConversationType.group
          : ConversationType.dm;
      return Conversation(
        id: id,
        title: (item['title'] ?? item['name'] ?? id).toString(),
        type: type,
        subtitle: '${type == ConversationType.group ? '群聊' : '私聊'} · $id',
        lastMessagePreview: (item['last_message'] ?? '').toString(),
        lastMessageAt:
            DateTime.tryParse((item['updated_at'] ?? '').toString()) ??
                DateTime.now(),
        unreadCount: (item['unread_count'] as num?)?.toInt() ?? 0,
      );
    }).toList();
  }

  @override
  Future<List<ChatMessage>> fetchMessages(String conversationId) async {
    final resp = await _client
        .get(
          _endpoint(
            '/conversations/${Uri.encodeComponent(conversationId)}/messages',
          ),
          headers: _headers(),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception('拉取消息失败（HTTP ${resp.statusCode}）');
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final rawList = decoded is List
        ? decoded
        : (decoded is Map<String, dynamic> && decoded['items'] is List
            ? decoded['items'] as List
            : const <dynamic>[]);

    final myUid = _session?.uid ?? '';
    return rawList.whereType<Map<String, dynamic>>().map((item) {
      final senderId = (item['sender_id'] ?? item['senderId'] ?? '').toString();
      return ChatMessage(
        id: (item['id'] ?? '${conversationId}_${item['seq']}').toString(),
        conversationId: conversationId,
        seq: (item['seq'] as num?)?.toInt() ?? 0,
        senderId: senderId,
        senderName:
            (item['sender_name'] ?? item['senderName'] ?? senderId).toString(),
        content: (item['content'] ?? '').toString(),
        createdAt:
            DateTime.tryParse((item['created_at'] ?? '').toString()) ??
                DateTime.now(),
        isMine: senderId == myUid,
        recalled: item['recalled'] == true,
        recalledBy: item['recalled_by']?.toString(),
      );
    }).toList();
  }

  @override
  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String content,
  }) async {
    final resp = await _client
        .post(
          _endpoint(
            '/conversations/${Uri.encodeComponent(conversationId)}/messages',
          ),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'content': content.trim()}),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception('发送消息失败（HTTP ${resp.statusCode}）');
    }

    final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final myUid = _session?.uid ?? '';
    final msg = ChatMessage(
      id: (data['id'] ?? '${conversationId}_${data['seq']}').toString(),
      conversationId: conversationId,
      seq: (data['seq'] as num?)?.toInt() ?? 0,
      senderId: myUid,
      senderName: '我 ($myUid)',
      content: (data['content'] ?? content.trim()).toString(),
      createdAt:
          DateTime.tryParse((data['created_at'] ?? '').toString()) ??
              DateTime.now(),
      isMine: true,
    );
    _notify();
    return msg;
  }

  @override
  Future<ChatMessage> recallMessage({
    required String conversationId,
    required int seq,
  }) async {
    final resp = await _client
        .post(
          _endpoint(
            '/conversations/${Uri.encodeComponent(conversationId)}/messages/$seq/recall',
          ),
          headers: _headers(),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception('撤回消息失败（HTTP ${resp.statusCode}）');
    }

    final myUid = _session?.uid ?? '';
    final recalled = ChatMessage(
      id: '${conversationId}_$seq',
      conversationId: conversationId,
      seq: seq,
      senderId: myUid,
      senderName: '我 ($myUid)',
      content: '',
      createdAt: DateTime.now(),
      isMine: true,
      recalled: true,
      recalledBy: myUid,
      recalledAt: DateTime.now(),
    );
    _notify();
    return recalled;
  }

  void _notify() {
    if (!_updatesController.isClosed) {
      _updatesController.add(null);
    }
  }

  @override
  void dispose() {
    _updatesController.close();
    _client.close();
  }
}
