import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/models.dart';
import '../services/handshake_service.dart';
import 'qingyu_backend.dart';

/// 青屿 IM v2.3 协议 HTTP + WebSocket 后端实现。
class HttpQingyuBackend implements QingyuBackend {
  HttpQingyuBackend({
    required this.serverInfo,
    http.Client? client,
    this.enableWebSocket = true,
  }) : _client = client ?? http.Client();

  static const Duration _timeout = Duration(seconds: 12);

  @override
  final ServerInfo serverInfo;

  final bool enableWebSocket;
  final http.Client _client;
  final StreamController<void> _updatesController =
      StreamController<void>.broadcast();
  final Random _random = Random();

  AuthSession? _session;
  UserProfile? _profile;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  bool _disposed = false;
  bool _wsClosedManually = false;

  @override
  AuthSession? get currentSession => _session;

  @override
  UserProfile? get currentProfile => _profile;

  @override
  Stream<void> get updates => _updatesController.stream;

  Uri _endpoint(String path) {
    final base = serverInfo.apiUri.toString().replaceAll(RegExp(r'/$'), '');
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    // 兼容 serverInfo.apiUri 为 origin（v2.3：https://host）或已含 /api 前缀
    if (base.endsWith('/api') && normalizedPath.startsWith('/api/')) {
      return Uri.parse('$base${normalizedPath.substring(4)}');
    }
    return Uri.parse('$base$normalizedPath');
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

  @override
  String resolveProtectedMediaUrl(String mediaId) {
    final token = _session?.token ?? '';
    final uri = _endpoint('/api/media/${Uri.encodeComponent(mediaId)}');
    if (token.isEmpty) return uri.toString();
    return uri.replace(queryParameters: <String, String>{'token': token}).toString();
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
        final msg =
            (decoded['error'] ?? decoded['message'] ?? '').toString().trim();
        if (msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return '$fallback（HTTP ${resp.statusCode}）';
  }

  DateTime _parseTimestamp(dynamic raw) {
    if (raw is num) {
      final ms = raw.toInt();
      if (ms > 0) return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null && asInt > 0) {
        return DateTime.fromMillisecondsSinceEpoch(asInt);
      }
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) return parsed;
    }
    return DateTime.now();
  }

  UserProfile _parseProfile(Map<String, dynamic> data,
      {String fallbackUid = ''}) {
    final userObj =
        data['user'] is Map<String, dynamic> ? data['user'] as Map<String, dynamic> : data;
    final uid = (userObj['uid'] ?? data['uid'] ?? fallbackUid).toString();
    final nickname = (userObj['nickname'] ??
            userObj['display_name'] ??
            userObj['name'] ??
            uid)
        .toString();
    final rawAvatar = userObj['avatar_url']?.toString().trim();
    final createdAtRaw = userObj['created_at'];
    return UserProfile(
      uid: uid,
      nickname: nickname,
      avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
      role: (userObj['role'] ?? 'member').toString(),
      createdAt: createdAtRaw == null ? null : _parseTimestamp(createdAtRaw),
      friendshipStatus: userObj['friendship_status']?.toString(),
    );
  }

  String _generateClientMsgId() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final rand = _random.nextInt(1 << 30).toRadixString(36);
    return 'and_${ts}_$rand';
  }

  // ---- WebSocket 实时推送 ----

  void _connectWs() {
    if (!enableWebSocket || _disposed || _session == null) return;
    _wsClosedManually = false;
    _openWs();
  }

  void _disconnectWs() {
    _wsClosedManually = true;
    _pingTimer?.cancel();
    _pingTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      unawaited(ws.close(1000, 'client logout').catchError((_) => null));
    }
  }

  Future<void> _openWs() async {
    if (_disposed || _wsClosedManually || _session == null) return;
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    await _wsSub?.cancel();
    _wsSub = null;

    final token = _session!.token;
    try {
      final socket = await WebSocket.connect(serverInfo.wsUri.toString())
          .timeout(const Duration(seconds: 10));
      if (_disposed || _wsClosedManually || _session?.token != token) {
        await socket.close();
        return;
      }
      _ws = socket;
      socket.add(jsonEncode(<String, dynamic>{
        'type': 'auth',
        'token': token,
      }));

      _wsSub = socket.listen(
        (dynamic raw) {
          try {
            final decoded = jsonDecode(raw.toString());
            if (decoded is! Map<String, dynamic>) return;
            final type = decoded['type']?.toString() ?? '';
            if (type == 'auth.ok') {
              _reconnectAttempt = 0;
              _pingTimer?.cancel();
              _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
                if (_ws != null && _ws!.readyState == WebSocket.open) {
                  _ws!.add(jsonEncode(const <String, dynamic>{'type': 'ping'}));
                }
              });
              _notify();
            } else if (type == 'auth.error') {
              _disconnectWs();
            } else if (type == 'profile.sync' &&
                decoded['user'] is Map<String, dynamic>) {
              final updated = _parseProfile(
                decoded['user'] as Map<String, dynamic>,
              );
              if (updated.uid == _session?.uid) {
                _applyProfile(updated);
              } else {
                _notify();
              }
            } else if (type == 'msg.new' ||
                type == 'msg.revoke' ||
                type == 'read.sync' ||
                type == 'room.updated') {
              _notify();
            }
          } catch (_) {}
        },
        onError: (_) => _scheduleWsReconnect(),
        onDone: () {
          final code = socket.closeCode;
          if (code == 4001) {
            _disconnectWs();
            return;
          }
          _scheduleWsReconnect();
        },
        cancelOnError: true,
      );
    } catch (_) {
      _scheduleWsReconnect();
    }
  }

  void _scheduleWsReconnect() {
    _pingTimer?.cancel();
    _pingTimer = null;
    if (_disposed || _wsClosedManually || _session == null) return;
    final seconds = min(15, 1 + _reconnectAttempt * 2);
    _reconnectAttempt += 1;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      unawaited(_openWs());
    });
  }

  // ---- 认证、设备与个人资料 ----

  @override
  Future<AuthSession> login({
    required String uid,
    required String password,
  }) async {
    final parsedUid = int.tryParse(uid.trim());
    if (parsedUid == null || parsedUid <= 0) {
      throw Exception('请输入有效的数字 UID（例如 10001）');
    }

    final resp = await _client
        .post(
          _endpoint('/api/auth/login'),
          headers: _headers(withAuth: false),
          body: jsonEncode(<String, dynamic>{
            'uid': parsedUid,
            'password': password,
            'platform': Platform.isAndroid ? 'android' : 'flutter',
            'device_name': Platform.isAndroid ? 'Android 手机' : 'Qingyu Flutter',
          }),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '登录失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final token = (data['token'] ?? '').toString();
    final resolvedUid = (data['uid'] ?? parsedUid).toString();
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
    _connectWs();
    _notify();
    return _session!;
  }

  @override
  Future<AuthSession> register({
    required String nickname,
    required String password,
    String? inviteCode,
  }) async {
    final resp = await _client
        .post(
          _endpoint('/api/auth/register'),
          headers: _headers(withAuth: false),
          body: jsonEncode(<String, dynamic>{
            'nickname': nickname.trim(),
            'password': password,
            if (inviteCode != null && inviteCode.trim().isNotEmpty)
              'invite_code': inviteCode.trim(),
            'platform': Platform.isAndroid ? 'android' : 'flutter',
            'device_name': Platform.isAndroid ? 'Android 手机' : 'Qingyu Flutter',
          }),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '注册失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final token = (data['token'] ?? '').toString();
    final resolvedUid = (data['uid'] ?? '').toString();
    final profile = _parseProfile(data, fallbackUid: resolvedUid);

    if (token.isEmpty || resolvedUid.isEmpty) {
      throw Exception('服务器未返回有效注册凭证');
    }

    _profile = profile;
    _session = AuthSession(
      host: serverInfo.host,
      uid: resolvedUid,
      token: token,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
    );
    _connectWs();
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
    _connectWs();
    try {
      await fetchProfile();
    } on UnauthorizedException {
      _disconnectWs();
      _session = null;
      _profile = null;
      _notify();
      rethrow;
    } catch (_) {
      _notify();
    }
  }

  @override
  Future<void> logout() async {
    if (_session != null) {
      try {
        await _client
            .post(_endpoint('/api/auth/logout'), headers: _headers())
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    _disconnectWs();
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
          _endpoint('/api/auth/password'),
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

    _disconnectWs();
    _session = null;
    _profile = null;
    _notify();
  }

  @override
  Future<UserProfile> fetchProfile() async {
    final resp = await _client
        .get(_endpoint('/api/me'), headers: _headers())
        .timeout(_timeout);

    if (resp.statusCode == 401) {
      throw UnauthorizedException(_extractError(resp, '登录凭证已失效，请重新登录'));
    }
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
          _endpoint('/api/me'),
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

    final timeoutSeconds =
        (60 + (bytes.length / (256 * 1024)).ceil()).clamp(60, 180);
    final http.Response resp;
    try {
      resp = await _client
          .post(
            _endpoint('/api/me/avatar'),
            headers: headers,
            body: bytes,
          )
          .timeout(Duration(seconds: timeoutSeconds));
    } on TimeoutException {
      throw Exception('上传头像超时，请检查网络或尝试换一张更小的图片');
    }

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

  // ---- 会话与消息（/api/rooms） ----

  List<MessageAttachment> _parseAttachments(dynamic raw) {
    if (raw is! List) return const <MessageAttachment>[];
    return raw.whereType<Map<String, dynamic>>().map((att) {
      return MessageAttachment(
        id: (att['id'] ?? '').toString(),
        kind: (att['kind'] ?? 'file').toString(),
        name: att['name']?.toString(),
        mime: att['mime']?.toString(),
        size: (att['size'] as num?)?.toInt(),
        duration: (att['duration'] as num?)?.toDouble(),
      );
    }).where((a) => a.id.isNotEmpty).toList();
  }

  ChatMessage _parseMessage(Map<String, dynamic> item, String fallbackRoomId) {
    final myUid = _session?.uid ?? '';
    final senderId =
        (item['sender_uid'] ?? item['sender_id'] ?? item['senderId'] ?? '')
            .toString();
    final rawAvatar =
        (item['sender_avatar_url'] ?? item['senderAvatarUrl'])?.toString().trim();
    final deletedAt = item['deleted_at'];
    final revoked = item['revoked'] == true ||
        item['recalled'] == true ||
        deletedAt != null;

    return ChatMessage(
      id: (item['id'] ?? '${fallbackRoomId}_${item['seq']}').toString(),
      conversationId: (item['room_id'] ?? fallbackRoomId).toString(),
      seq: (item['seq'] as num?)?.toInt() ?? 0,
      senderId: senderId,
      senderName: (item['sender_nickname'] ??
              item['sender_name'] ??
              item['senderName'] ??
              senderId)
          .toString(),
      content: (item['text'] ?? item['content'] ?? '').toString(),
      createdAt: _parseTimestamp(item['created_at']),
      isMine: senderId == myUid,
      senderAvatarUrl:
          (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
      replyToId: item['reply_to_id']?.toString(),
      attachments: _parseAttachments(item['attachments']),
      recalled: revoked,
      recalledBy: item['recalled_by']?.toString(),
      recalledAt: deletedAt == null ? null : _parseTimestamp(deletedAt),
    );
  }

  @override
  Future<List<Conversation>> fetchConversations() async {
    final resp = await _client
        .get(_endpoint('/api/rooms'), headers: _headers())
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
      final lastMsg = item['last_message'];
      String preview = '';
      if (lastMsg is String) {
        preview = lastMsg;
      } else if (lastMsg is Map<String, dynamic>) {
        preview = lastMsg['revoked'] == true
            ? '已撤回一条消息'
            : (lastMsg['text'] ?? '').toString();
      }

      return Conversation(
        id: id,
        title: (item['title'] ?? item['name'] ?? id).toString(),
        type: type,
        subtitle: '${type == ConversationType.group ? '群聊' : '私聊'} · $id',
        lastMessagePreview: preview,
        lastMessageAt: _parseTimestamp(item['updated_at']),
        unreadCount: (item['unread_count'] as num?)?.toInt() ?? 0,
        avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
        peerUid: (item['peer_uid'] as num?)?.toInt(),
        myRole: (item['my_role'] ?? 'member').toString(),
        lastSeq: (item['last_seq'] as num?)?.toInt() ?? 0,
        readSeq: (item['read_seq'] as num?)?.toInt() ?? 0,
      );
    }).toList();
  }

  @override
  Future<List<ChatMessage>> fetchMessages(
    String conversationId, {
    int sinceSeq = 0,
    int limit = 100,
  }) async {
    final uri = _endpoint(
      '/api/rooms/${Uri.encodeComponent(conversationId)}/messages',
    ).replace(queryParameters: <String, String>{
      'since_seq': sinceSeq.toString(),
      'limit': limit.toString(),
    });

    final resp = await _client.get(uri, headers: _headers()).timeout(_timeout);

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '拉取消息失败'));
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final rawList = decoded is List
        ? decoded
        : (decoded is Map<String, dynamic> && decoded['items'] is List
            ? decoded['items'] as List
            : const <dynamic>[]);

    return rawList
        .whereType<Map<String, dynamic>>()
        .map((item) => _parseMessage(item, conversationId))
        .toList();
  }

  @override
  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String content,
    String? replyToId,
    List<MessageAttachment> attachments = const <MessageAttachment>[],
  }) async {
    final resp = await _client
        .post(
          _endpoint(
            '/api/rooms/${Uri.encodeComponent(conversationId)}/messages',
          ),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'client_msg_id': _generateClientMsgId(),
            'text': content.trim(),
            if (replyToId != null && replyToId.isNotEmpty)
              'reply_to_id': replyToId,
            if (attachments.isNotEmpty)
              'attachments': attachments.map((a) => a.toJson()).toList(),
          }),
        )
        .timeout(_timeout);

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '发送消息失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final msgMap = data['message'] is Map<String, dynamic>
        ? data['message'] as Map<String, dynamic>
        : data;
    final msg = _parseMessage(msgMap, conversationId);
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
            '/api/rooms/${Uri.encodeComponent(conversationId)}/messages/$seq/revoke',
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

  @override
  Future<void> markRoomRead({
    required String conversationId,
    required int readSeq,
  }) async {
    if (readSeq <= 0) return;
    try {
      await _client
          .post(
            _endpoint('/api/rooms/${Uri.encodeComponent(conversationId)}/read'),
            headers: _headers(),
            body: jsonEncode(<String, dynamic>{'read_seq': readSeq}),
          )
          .timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  // ---- 富媒体与语音转文字 ----

  @override
  Future<MessageAttachment> uploadMedia({
    required List<int> bytes,
    required String filename,
    required String kind,
    String contentType = 'application/octet-stream',
    double duration = 0,
  }) async {
    final uri = _endpoint('/api/media').replace(queryParameters: <String, String>{
      'kind': kind,
      'name': filename,
      'duration': duration.toString(),
    });
    final headers = _headers(contentType: contentType)
      ..['X-Filename'] = Uri.encodeComponent(filename);

    final timeoutSeconds =
        (60 + (bytes.length ~/ (256 * 1024))).clamp(60, 600);
    final resp = await _client
        .post(uri, headers: headers, body: bytes)
        .timeout(Duration(seconds: timeoutSeconds));

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '上传附件失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    return MessageAttachment(
      id: (data['id'] ?? '').toString(),
      kind: (data['kind'] ?? kind).toString(),
      name: (data['name'] ?? filename).toString(),
      mime: data['mime']?.toString(),
      size: (data['size'] as num?)?.toInt(),
      duration: (data['duration'] as num?)?.toDouble(),
    );
  }

  @override
  Future<String> transcribeMedia(String mediaId) async {
    final resp = await _client
        .post(
          _endpoint('/api/transcribe'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'id': mediaId}),
        )
        .timeout(const Duration(seconds: 60));

    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '语音转文字失败'));
    }

    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    return (data['text'] ?? '').toString().trim();
  }

  // ---- 搜索、好友与群成员 ----

  @override
  Future<UserProfile?> searchUser(int uid) async {
    final uri = _endpoint('/api/users/search')
        .replace(queryParameters: <String, String>{'uid': uid.toString()});
    final resp = await _client.get(uri, headers: _headers()).timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '搜索用户失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final userMap = data['user'];
    if (userMap is! Map<String, dynamic>) return null;
    return _parseProfile(userMap);
  }

  @override
  Future<FriendsOverview> fetchFriends() async {
    final resp = await _client
        .get(_endpoint('/api/friends'), headers: _headers())
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '加载好友列表失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final friendsRaw = data['friends'] is List ? data['friends'] as List : const <dynamic>[];
    final incomingRaw = data['incoming_requests'] is List
        ? data['incoming_requests'] as List
        : const <dynamic>[];

    final friends = friendsRaw
        .whereType<Map<String, dynamic>>()
        .map((m) => _parseProfile(m))
        .toList();

    final incoming = incomingRaw.whereType<Map<String, dynamic>>().map((m) {
      final userMap = m['user'] is Map<String, dynamic>
          ? m['user'] as Map<String, dynamic>
          : null;
      final reqUid = (m['requester_uid'] as num?)?.toInt() ?? 0;
      return FriendRequestItem(
        id: (m['id'] ?? '').toString(),
        requesterUid: reqUid,
        targetUid: (m['target_uid'] as num?)?.toInt() ?? 0,
        nickname: (userMap?['nickname'] ?? m['nickname'] ?? 'UID $reqUid').toString(),
        avatarUrl: (userMap?['avatar_url'] ?? m['avatar_url'])?.toString(),
        note: m['note']?.toString(),
        status: (m['status'] ?? 'pending').toString(),
      );
    }).toList();

    return FriendsOverview(friends: friends, incomingRequests: incoming);
  }

  @override
  Future<String?> sendFriendRequest(int targetUid, {String? note}) async {
    final resp = await _client
        .post(
          _endpoint('/api/friends/request'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'target_uid': targetUid,
            if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          }),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '发送好友申请失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    _notify();
    return data['room_id']?.toString();
  }

  @override
  Future<String?> acceptFriendRequest(String requestId) async {
    final resp = await _client
        .post(
          _endpoint('/api/friends/accept'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'request_id': requestId}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '同意好友申请失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    _notify();
    return data['room_id']?.toString();
  }

  @override
  Future<void> rejectFriendRequest(String requestId) async {
    final resp = await _client
        .post(
          _endpoint('/api/friends/reject'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'request_id': requestId}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '拒绝好友申请失败'));
    }
    _notify();
  }

  @override
  Future<void> deleteFriend(int targetUid) async {
    final resp = await _client
        .delete(
          _endpoint('/api/friends/$targetUid'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '删除好友失败'));
    }
    _notify();
  }

  @override
  Future<String> createDm(int targetUid) async {
    final resp = await _client
        .post(
          _endpoint('/api/rooms/dm'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'target_uid': targetUid}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '无法创建私聊'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    _notify();
    return (data['id'] ?? '').toString();
  }

  @override
  Future<String> createGroup({
    required String title,
    List<int> memberUids = const <int>[],
  }) async {
    final resp = await _client
        .post(
          _endpoint('/api/rooms/group'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'title': title.trim(),
            'member_uids': memberUids,
          }),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '创建群聊失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    _notify();
    return (data['id'] ?? '').toString();
  }

  @override
  Future<List<RoomMember>> fetchRoomMembers(String roomId) async {
    final resp = await _client
        .get(
          _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}/members'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '获取群成员失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final raw = data['items'] is List ? data['items'] as List : const <dynamic>[];
    return raw.whereType<Map<String, dynamic>>().map((m) {
      final rawAvatar = m['avatar_url']?.toString().trim();
      return RoomMember(
        uid: (m['uid'] as num?)?.toInt() ?? 0,
        nickname: (m['nickname'] ?? m['uid'] ?? '').toString(),
        avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
        role: (m['role'] ?? 'member').toString(),
        userRole: (m['user_role'] ?? 'member').toString(),
      );
    }).toList();
  }

  @override
  Future<List<RoomMember>> addGroupMembers(
    String roomId,
    List<int> memberUids,
  ) async {
    final resp = await _client
        .post(
          _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}/members'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'member_uids': memberUids}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '添加群成员失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final raw = data['items'] is List ? data['items'] as List : const <dynamic>[];
    _notify();
    return raw.whereType<Map<String, dynamic>>().map((m) {
      final rawAvatar = m['avatar_url']?.toString().trim();
      return RoomMember(
        uid: (m['uid'] as num?)?.toInt() ?? 0,
        nickname: (m['nickname'] ?? m['uid'] ?? '').toString(),
        avatarUrl: (rawAvatar == null || rawAvatar.isEmpty) ? null : rawAvatar,
        role: (m['role'] ?? 'member').toString(),
        userRole: (m['user_role'] ?? 'member').toString(),
      );
    }).toList();
  }

  @override
  Future<void> removeGroupMember(String roomId, int targetUid) async {
    final resp = await _client
        .delete(
          _endpoint(
              '/api/rooms/${Uri.encodeComponent(roomId)}/members/$targetUid'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '操作群成员失败'));
    }
    _notify();
  }

  @override
  Future<String> updateGroupTitle(String roomId, String title) async {
    final resp = await _client
        .patch(
          _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'title': title.trim()}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '修改群名称失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    _notify();
    return (data['title'] ?? title.trim()).toString();
  }

  @override
  Future<void> dissolveGroup(String roomId) async {
    final resp = await _client
        .delete(
          _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '解散群聊失败'));
    }
    _notify();
  }

  @override
  Future<void> transferGroupOwner(String roomId, int targetUid) async {
    final resp = await _client
        .post(
          _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}/transfer'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'target_uid': targetUid}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '转让群主失败'));
    }
    _notify();
  }

  @override
  Future<void> updateGroupMemberRole(
    String roomId,
    int targetUid,
    String role,
  ) async {
    final resp = await _client
        .patch(
          _endpoint(
              '/api/rooms/${Uri.encodeComponent(roomId)}/members/$targetUid'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'role': role}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '修改成员角色失败'));
    }
    _notify();
  }

  @override
  Future<String> uploadGroupAvatar({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    final headers = _headers(contentType: contentType)
      ..['X-Filename'] = Uri.encodeComponent(filename);
    final timeoutSeconds =
        (60 + (bytes.length / (256 * 1024)).ceil()).clamp(60, 180).toInt();
    final http.Response resp;
    try {
      resp = await _client
          .post(
            _endpoint('/api/rooms/${Uri.encodeComponent(roomId)}/avatar'),
            headers: headers,
            body: bytes,
          )
          .timeout(Duration(seconds: timeoutSeconds));
    } on TimeoutException {
      throw Exception('上传群头像超时，请检查网络或尝试换一张更小的图片');
    }
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '上传群头像失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final avatarUrl = (data['avatar_url'] ?? '').toString();
    _notify();
    return avatarUrl;
  }

  // ---- 设备管理 ----

  @override
  Future<List<DeviceInfo>> fetchDevices() async {
    final resp = await _client
        .get(_endpoint('/api/devices'), headers: _headers())
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '获取设备列表失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final raw = data['items'] is List ? data['items'] as List : const <dynamic>[];
    return raw.whereType<Map<String, dynamic>>().map((d) {
      return DeviceInfo(
        id: (d['id'] ?? '').toString(),
        platform: (d['platform'] ?? '').toString(),
        deviceName: (d['device_name'] ?? '未知设备').toString(),
        lastSeenAt: _parseTimestamp(d['last_seen_at']),
        current: d['current'] == true,
      );
    }).toList();
  }

  @override
  Future<void> revokeDevice(String deviceId) async {
    final resp = await _client
        .delete(
          _endpoint('/api/devices/${Uri.encodeComponent(deviceId)}'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '吊销设备失败'));
    }
  }

  // ---- 管理员邀请码 ----

  @override
  Future<List<InviteCodeItem>> fetchInvites() async {
    final resp = await _client
        .get(_endpoint('/api/admin/invites'), headers: _headers())
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '获取邀请码失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final raw = data['items'] is List ? data['items'] as List : const <dynamic>[];
    return raw.whereType<Map<String, dynamic>>().map((inv) {
      return InviteCodeItem(
        code: (inv['code'] ?? '').toString(),
        status: (inv['status'] ?? '').toString(),
        expiresAt: _parseTimestamp(inv['expires_at']),
        usedBy: (inv['used_by'] as num?)?.toInt(),
      );
    }).toList();
  }

  @override
  Future<InviteCodeItem> createInvite({int expiresInHours = 72}) async {
    final resp = await _client
        .post(
          _endpoint('/api/admin/invites'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'expires_in_hours': expiresInHours}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '生成邀请码失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    return InviteCodeItem(
      code: (data['code'] ?? '').toString(),
      status: 'active',
      expiresAt: _parseTimestamp(data['expires_at']),
      usedBy: (data['used_by'] as num?)?.toInt(),
    );
  }

  @override
  Future<void> deleteInvite(String code) async {
    final resp = await _client
        .delete(
          _endpoint('/api/admin/invites/${Uri.encodeComponent(code)}'),
          headers: _headers(),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '作废邀请码失败'));
    }
  }

  // ---- 管理员 Bot 管理 ----

  BotAccount _parseBot(Map<String, dynamic> raw) {
    final av = raw['avatar_url']?.toString().trim();
    return BotAccount(
      uid: (raw['uid'] as num?)?.toInt() ?? 0,
      nickname: (raw['nickname'] ?? raw['uid'] ?? '').toString(),
      avatarUrl: (av == null || av.isEmpty) ? null : av,
      deviceCount: (raw['device_count'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<BotAccount>> fetchBots() async {
    final resp = await _client
        .get(_endpoint('/api/admin/bots'), headers: _headers())
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '获取 Bot 列表失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final raw = data['items'] is List ? data['items'] as List : const <dynamic>[];
    return raw.whereType<Map<String, dynamic>>().map(_parseBot).toList();
  }

  @override
  Future<BotCreatedResult> createBot(String nickname, {String? password}) async {
    final resp = await _client
        .post(
          _endpoint('/api/admin/bots'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            'nickname': nickname.trim(),
            if (password != null && password.trim().isNotEmpty)
              'password': password.trim(),
          }),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '创建 Bot 失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final botMap = data['bot'] is Map<String, dynamic>
        ? data['bot'] as Map<String, dynamic>
        : <String, dynamic>{};
    return BotCreatedResult(
      bot: _parseBot(botMap),
      token: (data['token'] ?? '').toString(),
      password: data['password']?.toString(),
    );
  }

  @override
  Future<BotAccount> updateBotNickname(int botUid, String nickname) async {
    final resp = await _client
        .patch(
          _endpoint('/api/admin/bots/$botUid'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{'nickname': nickname.trim()}),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '修改 Bot 昵称失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final botMap = data['bot'] is Map<String, dynamic>
        ? data['bot'] as Map<String, dynamic>
        : <String, dynamic>{};
    return _parseBot(botMap);
  }

  @override
  Future<BotAccount> uploadBotAvatar({
    required int botUid,
    required List<int> bytes,
    required String filename,
    required String contentType,
  }) async {
    final headers = _headers(contentType: contentType)
      ..['X-Filename'] = Uri.encodeComponent(filename);
    final timeoutSeconds =
        (60 + (bytes.length / (256 * 1024)).ceil()).clamp(60, 180);
    final http.Response resp;
    try {
      resp = await _client
          .post(
            _endpoint('/api/admin/bots/$botUid/avatar'),
            headers: headers,
            body: bytes,
          )
          .timeout(Duration(seconds: timeoutSeconds));
    } on TimeoutException {
      throw Exception('上传 Bot 头像超时，请检查网络或确认服务端已更新 10MB 限制');
    }
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '上传 Bot 头像失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    final botMap = data['bot'] is Map<String, dynamic>
        ? data['bot'] as Map<String, dynamic>
        : <String, dynamic>{};
    return _parseBot(botMap);
  }

  @override
  Future<String> issueBotToken(int botUid, {String? deviceName}) async {
    final resp = await _client
        .post(
          _endpoint('/api/admin/bots/$botUid/token'),
          headers: _headers(),
          body: jsonEncode(<String, dynamic>{
            if (deviceName != null && deviceName.trim().isNotEmpty)
              'device_name': deviceName.trim(),
          }),
        )
        .timeout(_timeout);
    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw Exception(_extractError(resp, '签发 Bot Token 失败'));
    }
    final data =
        jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
    return (data['token'] ?? '').toString();
  }

  @override
  Future<void> deleteBot(int botUid) async {
    final resp = await _client
        .delete(_endpoint('/api/admin/bots/$botUid'), headers: _headers())
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception(_extractError(resp, '删除 Bot 失败'));
    }
  }

  void _notify() {
    if (!_updatesController.isClosed) {
      _updatesController.add(null);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _disconnectWs();
    _updatesController.close();
    _client.close();
  }
}
