import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

class StoredHostAuth {
  const StoredHostAuth({
    required this.host,
    required this.uid,
    required this.token,
    this.displayName,
    this.avatarUrl,
  });

  final String host;
  final String uid;
  final String token;
  final String? displayName;
  final String? avatarUrl;
}

/// 严格按 host 分 key 隔离存储每个服务器的 token 与 uid。
class HostAuthStorage {
  static const String _lastServerKey = 'qingyu.last_server_url';
  static const String _lastServerInfoKey = 'qingyu.last_server_info';
  static const String _themeModeKey = 'qingyu.theme_mode';

  static String normalizeHostKey(String host) {
    final trimmed = host.trim().toLowerCase();
    if (trimmed.isEmpty) {
      throw ArgumentError('host 不能为空');
    }
    return trimmed;
  }

  static String tokenKey(String host) =>
      'qingyu.host.${normalizeHostKey(host)}.token';

  static String uidKey(String host) =>
      'qingyu.host.${normalizeHostKey(host)}.uid';

  static String displayNameKey(String host) =>
      'qingyu.host.${normalizeHostKey(host)}.display_name';

  static String avatarUrlKey(String host) =>
      'qingyu.host.${normalizeHostKey(host)}.avatar_url';

  Future<void> saveAuth({
    required String host,
    required String uid,
    required String token,
    String? displayName,
    String? avatarUrl,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(tokenKey(host), token);
    await prefs.setString(uidKey(host), uid);
    if (displayName != null && displayName.trim().isNotEmpty) {
      await prefs.setString(displayNameKey(host), displayName.trim());
    }
    if (avatarUrl != null && avatarUrl.trim().isNotEmpty) {
      await prefs.setString(avatarUrlKey(host), avatarUrl.trim());
    }
  }

  Future<StoredHostAuth?> loadAuth(String host) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(tokenKey(host));
    final uid = prefs.getString(uidKey(host));
    if (token == null || token.isEmpty || uid == null || uid.isEmpty) {
      return null;
    }
    return StoredHostAuth(
      host: normalizeHostKey(host),
      uid: uid,
      token: token,
      displayName: prefs.getString(displayNameKey(host)),
      avatarUrl: prefs.getString(avatarUrlKey(host)),
    );
  }

  Future<void> clearAuth(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(tokenKey(host));
    await prefs.remove(uidKey(host));
    await prefs.remove(displayNameKey(host));
    await prefs.remove(avatarUrlKey(host));
  }

  Future<void> saveLastServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastServerKey, url.trim());
  }

  Future<String?> loadLastServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastServerKey);
  }

  Future<void> saveLastServerInfo(ServerInfo info) async {
    final prefs = await SharedPreferences.getInstance();
    final payload = jsonEncode(<String, dynamic>{
      'name': info.name,
      'host': info.host,
      'baseUri': info.baseUri.toString(),
      'apiUri': info.apiUri.toString(),
      'wsUri': info.wsUri.toString(),
      'protocolVersion': info.protocolVersion,
      'proto': info.proto,
      'minClient': info.minClient,
      'registerMode': info.registerMode,
    });
    await prefs.setString(_lastServerInfoKey, payload);
  }

  Future<ServerInfo?> loadLastServerInfo() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastServerInfoKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final host = (decoded['host'] ?? '').toString().trim();
      final baseUri = Uri.tryParse((decoded['baseUri'] ?? '').toString());
      final apiUri = Uri.tryParse((decoded['apiUri'] ?? '').toString());
      final wsUri = Uri.tryParse((decoded['wsUri'] ?? '').toString());
      if (host.isEmpty || baseUri == null || apiUri == null || wsUri == null) {
        return null;
      }
      return ServerInfo(
        name: (decoded['name'] ?? host).toString(),
        host: host,
        baseUri: baseUri,
        apiUri: apiUri,
        wsUri: wsUri,
        protocolVersion: (decoded['protocolVersion'] ?? 'v1').toString(),
        proto: (decoded['proto'] as num?)?.toInt() ?? 1,
        minClient: (decoded['minClient'] as num?)?.toInt() ?? 1,
        registerMode: (decoded['registerMode'] ?? 'invite').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode.name);
  }

  Future<ThemeMode> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_themeModeKey);
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }
}
