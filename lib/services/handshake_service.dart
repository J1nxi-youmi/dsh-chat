import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';

enum HandshakeErrorKind {
  /// 网络不可达、DNS 失败、超时或服务器拒绝连接
  cannotConnect,

  /// 返回内容不符合青屿协议，或 api/ws 地址与请求域名不同源
  notQingyuServer,

  /// 服务器协议版本与当前客户端不兼容
  versionMismatch,
}

class HandshakeException implements Exception {
  const HandshakeException({
    required this.kind,
    required this.message,
    this.detail,
  });

  final HandshakeErrorKind kind;
  final String message;
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message（$detail）';
}

class HandshakeService {
  HandshakeService({http.Client? client}) : _client = client ?? http.Client();

  static const Duration timeout = Duration(seconds: 5);
  static const int supportedProtocolMajor = 1;

  final http.Client _client;

  static bool _isLoopbackHost(String host) {
    final lower = host.toLowerCase();
    return lower == 'localhost' || lower == '127.0.0.1' || lower == '::1';
  }

  static int _effectivePort(Uri uri) {
    if (uri.hasPort) return uri.port;
    final s = uri.scheme.toLowerCase();
    if (s == 'https' || s == 'wss') return 443;
    return 80;
  }

  static bool isSameOrigin(Uri a, Uri b) {
    return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
        a.host.toLowerCase() == b.host.toLowerCase() &&
        _effectivePort(a) == _effectivePort(b);
  }

  static bool isSameHostAndPort(Uri a, Uri b) {
    return a.host.toLowerCase() == b.host.toLowerCase() &&
        _effectivePort(a) == _effectivePort(b);
  }

  static String canonicalHostKey(Uri uri) {
    final host = uri.host.toLowerCase();
    final port = _effectivePort(uri);
    final isDefaultPort = (uri.scheme == 'https' && port == 443) ||
        (uri.scheme == 'http' && port == 80);
    return isDefaultPort ? host : '$host:$port';
  }

  /// 规范化用户输入的服务器域名：
  /// - 无协议前缀时自动补 https://（kDebugMode 下的 127.0.0.1 / localhost 自动补 http://）
  /// - 仅 kDebugMode 放行 127.0.0.1 / localhost
  static Uri normalizeServerUri(
    String rawInput, {
    bool isDebug = kDebugMode,
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '请输入服务器域名',
      );
    }

    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(trimmed);
    String candidate;
    if (hasScheme) {
      candidate = trimmed;
    } else {
      final bareHost = trimmed.split('/').first.split(':').first.toLowerCase();
      if (isDebug && _isLoopbackHost(bareHost)) {
        candidate = 'http://$trimmed';
      } else {
        candidate = 'https://$trimmed';
      }
    }

    final parsed = Uri.tryParse(candidate);
    if (parsed == null || parsed.host.isEmpty) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '服务器域名格式不正确，请检查后重试',
      );
    }

    final scheme = parsed.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '仅支持 HTTPS 协议连接服务器',
      );
    }

    final loopback = _isLoopbackHost(parsed.host);
    if (loopback && !isDebug) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '正式版不允许连接本地回环地址（127.0.0.1 / localhost），请填写公网 HTTPS 域名',
      );
    }

    if (scheme == 'http' && !(isDebug && loopback)) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '生产环境仅支持 HTTPS 连接，请使用 HTTPS 域名',
      );
    }

    return Uri(
      scheme: scheme,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
    );
  }

  /// 请求 GET /api/handshake（5 秒超时），严格对齐青屿 v2.3 握手协议。
  Future<ServerInfo> handshake(
    String rawInput, {
    bool isDebug = kDebugMode,
  }) async {
    final baseUri = normalizeServerUri(rawInput, isDebug: isDebug);
    final handshakeUri = baseUri.resolve('/api/handshake');

    http.Response response;
    try {
      response = await _client.get(
        handshakeUri,
        headers: const {
          'Accept': 'application/json',
          'X-Qingyu-Client': 'flutter-android',
        },
      ).timeout(timeout);
    } on TimeoutException {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '连不上这台服务器，检查地址或网络',
      );
    } catch (e) {
      throw HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '连不上这台服务器，检查地址或网络',
        detail: e.toString(),
      );
    }

    if (response.statusCode == 429) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '请求过于频繁，请稍后再试',
      );
    }

    if (response.statusCode != 200) {
      throw HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '这个地址不是青屿服务器',
        detail: 'HTTP ${response.statusCode}',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '这个地址不是青屿服务器',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '这个地址不是青屿服务器',
      );
    }

    final ok = decoded['ok'] == true;
    final protoNum = decoded['proto'];
    final minClientNum = decoded['min_client'];
    final apiRaw = decoded['api']?.toString().trim() ?? '';
    final wsRaw = decoded['ws']?.toString().trim() ?? '';

    if (!ok ||
        protoNum is! num ||
        minClientNum is! num ||
        apiRaw.isEmpty ||
        wsRaw.isEmpty) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '这个地址不是青屿服务器',
      );
    }

    final Uri resolvedApiUri;
    final Uri resolvedWsUri;
    try {
      final parsedApi = Uri.parse(apiRaw);
      final parsedWs = Uri.parse(wsRaw);
      resolvedApiUri = parsedApi.hasScheme ? parsedApi : baseUri.resolve(apiRaw);
      resolvedWsUri = parsedWs.hasScheme
          ? parsedWs
          : baseUri.replace(
              scheme: baseUri.scheme == 'https' ? 'wss' : 'ws',
              path: wsRaw,
            );
    } catch (_) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '这个地址不是青屿服务器',
      );
    }

    final expectedWsScheme = baseUri.scheme == 'https' ? 'wss' : 'ws';
    if (!isSameOrigin(baseUri, resolvedApiUri) ||
        !isSameHostAndPort(baseUri, resolvedWsUri) ||
        resolvedWsUri.scheme.toLowerCase() != expectedWsScheme) {
      throw HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '安全校验失败：服务器返回的 API 或 WS 地址与请求域名不同源',
        detail: '期望 ${baseUri.origin}，实际 ${resolvedApiUri.origin}',
      );
    }

    final proto = protoNum.toInt();
    final minClient = minClientNum.toInt();
    if (minClient > supportedProtocolMajor) {
      throw HandshakeException(
        kind: HandshakeErrorKind.versionMismatch,
        message: '服务器版本不匹配，请升级客户端',
        detail: '服务器最低要求 proto $minClient，当前客户端为 $supportedProtocolMajor',
      );
    }

    final serverName = (decoded['server_name'] ??
            decoded['serverName'] ??
            decoded['name'] ??
            baseUri.host)
        .toString()
        .trim();

    final registerRaw = (decoded['register'] ?? 'invite').toString().trim();
    final registerMode = (registerRaw == 'open' ||
            registerRaw == 'closed' ||
            registerRaw == 'invite')
        ? registerRaw
        : 'invite';

    return ServerInfo(
      name: serverName.isEmpty ? baseUri.host : serverName,
      host: canonicalHostKey(baseUri),
      baseUri: baseUri,
      apiUri: resolvedApiUri,
      wsUri: resolvedWsUri,
      protocolVersion: 'v$proto',
      proto: proto,
      minClient: minClient,
      registerMode: registerMode,
    );
  }

  void dispose() {
    _client.close();
  }
}
