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

  group('HandshakeService.handshake', () {
    test('合法同源青屿服务器握手成功', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://chat.example.com/api/handshake');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'protocol': 'qingyu',
            'protocol_version': '1.0',
            'server_name': '青屿测试服',
            'api': 'https://chat.example.com/api',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = HandshakeService(client: client);
      final info = await service.handshake('chat.example.com', isDebug: false);
      expect(info.name, '青屿测试服');
      expect(info.host, 'chat.example.com');
      expect(info.apiUri.toString(), 'https://chat.example.com/api');
      expect(info.protocolVersion, '1.0');
    });

    test('返回的 api 与请求域名不同源时拒绝连接', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'protocol': 'qingyu',
            'protocol_version': '1.0',
            'api': 'https://evil.example.org/api',
          }),
          200,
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

    test('协议版本不匹配时返回 versionMismatch', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'protocol': 'qingyu',
            'protocol_version': '2.0',
            'api': '/api',
          }),
          200,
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
