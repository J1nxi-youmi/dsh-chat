import 'dart:convert';

import 'package:dsh_chat/services/handshake_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('HandshakeService.normalizeServerUri', () {
    test('自动补全 https:// 并规范化域名', () {
      final uri = HandshakeService.normalizeServerUri(
        'chat.example.com',
        isDebug: false,
      );
      expect(uri.scheme, 'https');
      expect(uri.host, 'chat.example.com');
    });

    test('正式版禁止连接 localhost 与 127.0.0.1', () {
      expect(
        () => HandshakeService.normalizeServerUri(
          '127.0.0.1:8080',
          isDebug: false,
        ),
        throwsA(isA<HandshakeException>()),
      );
      expect(
        () => HandshakeService.normalizeServerUri(
          'localhost:8080',
          isDebug: false,
        ),
        throwsA(isA<HandshakeException>()),
      );
    });

    test('Debug 模式放行 localhost 与 127.0.0.1', () {
      final uri = HandshakeService.normalizeServerUri(
        '127.0.0.1:8080',
        isDebug: true,
      );
      expect(uri.scheme, 'http');
      expect(uri.host, '127.0.0.1');
      expect(uri.port, 8080);
    });
  });

  group('HandshakeService.handshake (v2.3)', () {
    test('合法同源青屿 v2.3 服务器握手成功', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://chat.example.com/api/handshake');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'server_name': '青屿测试服',
            'proto': 1,
            'min_client': 1,
            'api': 'https://chat.example.com',
            'ws': 'wss://chat.example.com/ws',
            'register': 'invite',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = HandshakeService(client: client);
      final info = await service.handshake('chat.example.com', isDebug: false);
      expect(info.name, '青屿测试服');
      expect(info.host, 'chat.example.com');
      expect(info.apiUri.toString(), 'https://chat.example.com');
      expect(info.wsUri.toString(), 'wss://chat.example.com/ws');
      expect(info.registerMode, 'invite');
      expect(info.proto, 1);
    });

    test('返回的 api 或 ws 与请求域名不同源时拒绝连接', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'server_name': '青屿',
            'proto': 1,
            'min_client': 1,
            'api': 'https://evil.example.org',
            'ws': 'wss://chat.example.com/ws',
            'register': 'invite',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = HandshakeService(client: client);
      await expectLater(
        service.handshake('chat.example.com', isDebug: false),
        throwsA(
          isA<HandshakeException>().having(
            (e) => e.kind,
            'kind',
            HandshakeErrorKind.notQingyuServer,
          ),
        ),
      );
    });

    test('min_client 大于客户端支持版本时返回 versionMismatch', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'ok': true,
            'server_name': '青屿',
            'proto': 2,
            'min_client': 2,
            'api': 'https://chat.example.com',
            'ws': 'wss://chat.example.com/ws',
            'register': 'invite',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = HandshakeService(client: client);
      await expectLater(
        service.handshake('chat.example.com', isDebug: false),
        throwsA(
          isA<HandshakeException>().having(
            (e) => e.kind,
            'kind',
            HandshakeErrorKind.versionMismatch,
          ),
        ),
      );
    });
  });
}
