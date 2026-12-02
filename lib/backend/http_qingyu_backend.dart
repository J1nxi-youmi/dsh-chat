import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../services/handshake_service.dart';
import 'qingyu_backend.dart';

/// 纯青屿协议 HTTP 后端实现。
class HttpQingyuBackend implements QingyuBackend {
  HttpQingyuBackend({
    required this.serverInfo,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const Duration _timeout = Duration(seconds: 10);

  @override
  final ServerInfo serverInfo;

  final http.Client _client;
  final StreamController<void> _updatesController =
      StreamController<void>.broadcast();

  AuthSession? _session;
  UserProfile? _profile;

  @override
  AuthSession? get currentSession => _session;

  @override
  UserProfile? get currentProfile => _profile;

  @override
  Stream<void> get updates => _updatesController.stream;

  Uri _endpoint(String path) {
    final base = serverInfo.apiUri.toString().replaceAll(RegExp(r'/$'), '');
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$cleanPath');
  }

  @override
  String? resolveMediaUrl(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return null;
    final resolved =
        parsed.hasScheme ? parsed : serverInfo.baseUri.resolve(trimmed);
    if (!HandshakeService.isSameOrigin(serverInfo.baseUri, resolved)) {
      return null;
    }
    return resolved.toString();
  }

  Map<String, String> _headers({
    bool withAuth = true,
    String? contentType = 'application/json; charset=utf-8',
  }) {
    final headers = <String, String>{
      'Accept': 'application/json',
    };
    if (contentType != null) {
      headers['Content-Type'] = contentType;
    }
    if (withAuth && _session != null) {
      headers['Authorization'] = 'Bearer ${_session!.token}';
    }
    return headers;
  }

  String _extractError(http.Response resp, String fallback) {
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final msg = (decoded['error'] ?? decoded['message'] ?? '').toString().trim();
        if (msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return '$fallback（HTTP ${resp.statusCode}）';
  }

  UserProfile _parseProfile(Map<String, dynamic> data, {String fallbackUid = ''}) {
    final uid = (data['uid'] ?? fallbackUid).toString();
    final nickname =
        (data['nickname'] ?? data['display_name'] ?? data['name'] ?? uid)
            .toString();
    final rawAvatar = data['avatar_url']?.toString().trim();
    return UserProfile(
      uid: uid,
      nickname: nickname,
      avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
      role: (data['role'] ?? 'user').toString(),
    );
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
      throw Exception(_extractError(resp, '登录失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final token = (data['token'] ?? '').toString();
    final resolvedUid = (data['uid'] ?? uid).toString();
    final profile = _parseProfile(data, fallbackUid: resolvedUid);

    if (token.isEmpty) {
      throw Exception('服务器未返回有效登录凭证');
    }

    _profile = profile;
    _session = AuthSession(
      host: serverInfo.host,
      uid: resolvedUid,
      token: token,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
    );
    _notify();
    return _session!;
  }

  @override
  Future<void> restoreSession(AuthSession session) async {
    _session = session;
    _profile = UserProfile(
      uid: session.uid,
      nickname: session.displayName,
      avatarUrl: session.avatarUrl,
    );
    try {
      await fetchProfile();
    } catch (_) {
      _notify();
    }
  }

  @override
  Future<void> logout() async {
    _session = null;
    _profile = null;
    _notify();
  }

  @override
  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    final resp = await _client
        .post(
          _endpoint('/auth/password'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'old_password': oldPassword,
            'new_password': newPassword,
          }),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '修改密码失败'));
    }

    _session = null;
    _profile = null;
    _notify();
  }

  @override
  Future<UserProfile> fetchProfile() async {
    final resp = await _client
        .get(_endpoint('/profile'), headers: _headers())
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '获取个人资料失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final profile = _parseProfile(data, fallbackUid: _session?.uid ?? '');
    _applyProfile(profile);
    return profile;
  }

  @override
  Future<UserProfile> updateNickname(String nickname) async {
    final resp = await _client
        .patch(
          _endpoint('/profile'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'nickname': nickname.trim()}),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '修改昵称失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final profile = _parseProfile(data, fallbackUid: _session?.uid ?? '');
    _applyProfile(profile);
    return profile;
  }

  @override
  Future<UserProfile> uploadAvatar({
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    final headers = _headers(contentType: contentType)
      ..['X-Filename'] = Uri.encodeComponent(filename);

    final resp = await _client
        .post(
          _endpoint('/profile/avatar'),
          headers: headers,
          body: bytes,
        )
        .timeout(const Duration(seconds: 20));

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '上传头像失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final profile = _parseProfile(data, fallbackUid: _session?.uid ?? '');
    _applyProfile(profile);
    return profile;
  }

  void _applyProfile(UserProfile profile) {
    _profile = profile;
    if (_session != null) {
      _session = AuthSession(
        host: _session!.host,
        uid: _session!.uid,
        token: _session!.token,
        displayName: profile.displayName,
        avatarUrl: profile.avatarUrl,
      );
    }
    _notify();
  }

  @override
  Future<List<Conversation>> fetchConversations() async {
    final resp = await _client
        .get(_endpoint('/conversations'), headers: _headers())
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '拉取会话列表失败'));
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
      final rawAvatar = item['avatar_url']?.toString().trim();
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
        avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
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
      throw Exception(_extractError(resp, '拉取消息失败'));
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
      final rawAvatar =
          (item['sender_avatar_url'] ?? item['senderAvatarUrl'])?.toString().trim();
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
        senderAvatarUrl:
            (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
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
      throw Exception(_extractError(resp, '发送消息失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final myUid = _session?.uid ?? '';
    final myName = _profile?.displayName ?? _session?.displayName ?? myUid;
    final rawAvatar =
        (data['sender_avatar_url'] ?? _profile?.avatarUrl)?.toString().trim();
    final msg = ChatMessage(
      id: (data['id'] ?? '${conversationId}_${data['seq']}').toString(),
      conversationId: conversationId,
      seq: (data['seq'] as num?)?.toInt() ?? 0,
      senderId: myUid,
      senderName: (data['sender_name'] ?? myName).toString(),
      content: (data['content'] ?? content.trim()).toString(),
      createdAt:
          DateTime.tryParse((data['created_at'] ?? '').toString()) ??
              DateTime.now(),
      isMine: true,
      senderAvatarUrl:
          (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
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
      throw Exception(_extractError(resp, '撤回消息失败'));
    }

    final myUid = _session?.uid ?? '';
    final recalled = ChatMessage(
      id: '${conversationId}_$seq',
      conversationId: conversationId,
      seq: seq,
      senderId: myUid,
      senderName: _profile?.displayName ?? myUid,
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
