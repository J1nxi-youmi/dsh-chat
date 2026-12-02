import 'dart:convert';

import 'package:dsh_chat/backend/http_qingyu_backend.dart';
import 'package:dsh_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final serverInfo = ServerInfo(
    name: '青屿测试服',
    host: 'qy.example.com',
    baseUri: Uri.parse('https://qy.example.com'),
    apiUri: Uri.parse('https://qy.example.com'),
    wsUri: Uri.parse('wss://qy.example.com/ws'),
    protocolVersion: 'v1',
  );

  const utf8JsonHeaders = <String, String>{
    'content-type': 'application/json; charset=utf-8',
  };

  test('v2.3 登录、资料、会话、发消息与改密接口路径及字段对齐', () async {
    final calls = <String>[];

    final client = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');

      if (request.method == 'POST' && request.url.path == '/api/auth/login') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['uid'], 10001);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'token': 'tok_1',
            'uid': 10001,
            'user': <String, dynamic>{
              'uid': 10001,
              'nickname': '管理员',
              'avatar_url': '',
              'role': 'admin',
            },
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      expect(request.headers['Authorization'], 'Bearer tok_1');

      if (request.method == 'GET' && request.url.path == '/api/me') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': 10001,
            'nickname': '管理员',
            'avatar_url': '',
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'PATCH' && request.url.path == '/api/me') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['nickname'], '青屿用户');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': 10001,
            'nickname': '青屿用户',
            'avatar_url': '',
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'POST' && request.url.path == '/api/me/avatar') {
        expect(request.headers['Content-Type'], 'image/png');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': 10001,
            'nickname': '青屿用户',
            'avatar_url': '/api/avatars/10001_1.png',
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'GET' && request.url.path == '/api/rooms') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'dm:10001_90001',
                'type': 'dm',
                'title': 'DSH',
                'avatar_url': '',
                'peer_uid': 90001,
                'my_role': 'member',
                'last_seq': 1,
                'read_seq': 1,
                'unread_count': 0,
                'last_message': '你好',
                'updated_at': 1700000000000,
              },
            ],
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'POST' &&
          request.url.path == '/api/rooms/dm%3A10001_90001/messages') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['text'], '测试消息');
        expect((body['client_msg_id'] as String).isNotEmpty, isTrue);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'seq': 2,
            'duplicated': false,
            'message': <String, dynamic>{
              'id': 'msg_2',
              'room_id': 'dm:10001_90001',
              'seq': 2,
              'sender_uid': 10001,
              'sender_nickname': '青屿用户',
              'sender_avatar_url': '/api/avatars/10001_1.png',
              'text': '测试消息',
              'attachments': <dynamic>[],
              'created_at': 1700000001000,
              'revoked': false,
            },
          }),
          201,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'POST' &&
          request.url.path == '/api/auth/password') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['old_password'], 'old123456');
        expect(body['new_password'], 'new123456');
        return http.Response(
          jsonEncode(<String, dynamic>{'ok': true}),
          200,
          headers: utf8JsonHeaders,
        );
      }

      return http.Response('not found', 404);
    });

    final backend = HttpQingyuBackend(
      serverInfo: serverInfo,
      client: client,
      enableWebSocket: false,
    );
    final session = await backend.login(uid: '10001', password: 'old123456');
    expect(session.token, 'tok_1');

    final fetched = await backend.fetchProfile();
    expect(fetched.displayName, '管理员');

    final renamed = await backend.updateNickname('青屿用户');
    expect(renamed.displayName, '青屿用户');

    final withAvatar = await backend.uploadAvatar(
      bytes: const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      filename: 'a.png',
      contentType: 'image/png',
    );
    expect(
      backend.resolveMediaUrl(withAvatar.avatarUrl),
      'https://qy.example.com/api/avatars/10001_1.png',
    );

    final rooms = await backend.fetchConversations();
    expect(rooms.length, 1);
    expect(rooms.first.id, 'dm:10001_90001');

    final sent = await backend.sendMessage(
      conversationId: 'dm:10001_90001',
      content: '测试消息',
    );
    expect(sent.seq, 2);
    expect(sent.content, '测试消息');

    await backend.changePassword(
      oldPassword: 'old123456',
      newPassword: 'new123456',
    );
    expect(backend.currentSession, isNull);
    expect(calls, <String>[
      'POST /api/auth/login',
      'GET /api/me',
      'PATCH /api/me',
      'POST /api/me/avatar',
      'GET /api/rooms',
      'POST /api/rooms/dm%3A10001_90001/messages',
      'POST /api/auth/password',
    ]);
  });
}
