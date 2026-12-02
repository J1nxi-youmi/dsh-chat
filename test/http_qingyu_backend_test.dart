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
    apiUri: Uri.parse('https://qy.example.com/api'),
    protocolVersion: '1.0',
  );

  const utf8JsonHeaders = <String, String>{
    'content-type': 'application/json; charset=utf-8',
  };

  test('登录、获取/修改昵称、上传头像与修改密码接口路径及字段对齐', () async {
    final calls = <String>[];

    final client = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');

      if (request.method == 'POST' && request.url.path == '/api/auth/login') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'token': 'tok_1',
            'uid': '10001',
            'nickname': '管理员',
            'avatar_url': null,
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      expect(request.headers['Authorization'], 'Bearer tok_1');

      if (request.method == 'GET' && request.url.path == '/api/profile') {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': '10001',
            'nickname': '管理员',
            'avatar_url': null,
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'PATCH' && request.url.path == '/api/profile') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['nickname'], '青屿用户');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': '10001',
            'nickname': '青屿用户',
            'avatar_url': null,
            'role': 'admin',
          }),
          200,
          headers: utf8JsonHeaders,
        );
      }

      if (request.method == 'POST' &&
          request.url.path == '/api/profile/avatar') {
        expect(request.headers['Content-Type'], 'image/png');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'uid': '10001',
            'nickname': '青屿用户',
            'avatar_url': '/api/avatars/10001_1.png',
            'role': 'admin',
          }),
          200,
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

    final backend = HttpQingyuBackend(serverInfo: serverInfo, client: client);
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

    await backend.changePassword(
      oldPassword: 'old123456',
      newPassword: 'new123456',
    );
    expect(backend.currentSession, isNull);
    expect(calls, <String>[
      'POST /api/auth/login',
      'GET /api/profile',
      'PATCH /api/profile',
      'POST /api/profile/avatar',
      'POST /api/auth/password',
    ]);
  });
}
