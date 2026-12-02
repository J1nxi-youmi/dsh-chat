import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class StoredHostAuth {
  const StoredHostAuth({
    required this.host,
    required this.uid,
    required this.token,
  });

  final String host;
  final String uid;
  final String token;
}

/// 严格按 host 分 key 隔离存储每个服务器的 token 与 uid。
class HostAuthStorage {
  static const String _lastServerKey = 'qingyu.last_server_url';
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

  Future<void> saveAuth({
    required String host,
    required String uid,
    required String token,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(tokenKey(host), token);
    await prefs.setString(uidKey(host), uid);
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
    );
  }

  Future<void> clearAuth(String host) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(tokenKey(host));
    await prefs.remove(uidKey(host));
  }

  Future<void> saveLastServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastServerKey, url.trim());
  }

  Future<String?> loadLastServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastServerKey);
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
