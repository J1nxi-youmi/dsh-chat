import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/models.dart';

enum HandshakeErrorKind {
  /// 网络不可达、DNS 失败、超时或服务器拒绝连接
  cannotConnect,

  /// 返回内容不符合青屿协议，或 api 地址与请求域名不同源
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
    return uri.scheme == 'https' ? 443 : 80;
  }

  static bool isSameOrigin(Uri a, Uri b) {
    return a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
        a.host.toLowerCase() == b.host.toLowerCase() &&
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

  /// 真实请求 GET /api/handshake（5 秒超时），区分 3 种错误并校验 api 同源。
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
          'X-Qingyu-Client': 'flutter-preview',
        },
      ).timeout(timeout);
    } on TimeoutException {
      throw const HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '连接服务器超时（5 秒），请检查域名或网络状态',
      );
    } catch (e) {
      throw HandshakeException(
        kind: HandshakeErrorKind.cannotConnect,
        message: '无法连接到服务器，请检查域名、网络或证书配置',
        detail: e.toString(),
      );
    }

    if (response.statusCode != 200) {
      throw HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '目标地址不是有效的青屿服务器',
        detail: 'HTTP ${response.statusCode}',
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '目标地址不是青屿服务器（返回内容不是合法 JSON）',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '目标地址不是青屿服务器（握手响应结构异常）',
      );
    }

    // 校验青屿协议标识
    final protocol = (decoded['protocol'] ??
            decoded['app'] ??
            decoded['product'] ??
            decoded['service'] ??
            '')
        .toString()
        .toLowerCase();
    final isQingyuProtocol = protocol == 'qingyu' ||
        protocol == 'qingyu-im' ||
        protocol == 'qingyu_im';

    final apiRaw = decoded['api']?.toString().trim() ?? '';
    if (!isQingyuProtocol || apiRaw.isEmpty) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '该域名不是青屿服务器（缺少青屿握手标识或 API 地址）',
      );
    }

    // 校验返回的 api 与请求域名同源
    final Uri resolvedApiUri;
    try {
      final parsedApi = Uri.parse(apiRaw);
      resolvedApiUri = parsedApi.hasScheme ? parsedApi : baseUri.resolve(apiRaw);
    } catch (_) {
      throw const HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '服务器返回的 API 地址无效，拒绝连接',
      );
    }

    if (!isSameOrigin(baseUri, resolvedApiUri)) {
      throw HandshakeException(
        kind: HandshakeErrorKind.notQingyuServer,
        message: '安全校验失败：服务器返回的 API 地址与请求域名不同源',
        detail: '期望 ${baseUri.origin}，实际 ${resolvedApiUri.origin}',
      );
    }

    // 校验协议版本是否匹配
    final versionRaw = (decoded['protocol_version'] ??
            decoded['protocolVersion'] ??
            decoded['version'] ??
            '')
        .toString()
        .trim();
    final major = _parseMajorVersion(versionRaw);
    if (major == null || major != supportedProtocolMajor) {
      throw HandshakeException(
        kind: HandshakeErrorKind.versionMismatch,
        message: '协议版本不匹配：当前客户端仅支持 v$supportedProtocolMajor.x 服务器',
        detail: versionRaw.isEmpty ? '服务器未提供版本号' : '服务器版本：$versionRaw',
      );
    }

    final serverName = (decoded['server_name'] ??
            decoded['serverName'] ??
            decoded['name'] ??
            baseUri.host)
        .toString()
        .trim();

    return ServerInfo(
      name: serverName.isEmpty ? baseUri.host : serverName,
      host: canonicalHostKey(baseUri),
      baseUri: baseUri,
      apiUri: resolvedApiUri,
      protocolVersion: versionRaw,
      isMock: false,
    );
  }

  static int? _parseMajorVersion(String raw) {
    if (raw.isEmpty) return null;
    final cleaned = raw.startsWith('v') || raw.startsWith('V')
        ? raw.substring(1)
        : raw;
    final majorPart = cleaned.split('.').first;
    return int.tryParse(majorPart);
  }

  void dispose() {
    _client.close();
  }
}
