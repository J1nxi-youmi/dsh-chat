import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// 按 host 隔离的本地轻量状态缓存（隐藏会话、隐藏消息、自定义表情包、语音转写结果）。
class HostLocalCache {
  HostLocalCache(this.host);

  final String host;

  String _ns(String key) => 'qy_host_${host.toLowerCase()}_$key';

  Future<Set<String>> loadHiddenRooms() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_ns('hidden_rooms')) ?? const <String>[])
        .toSet();
  }

  Future<void> saveHiddenRooms(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_ns('hidden_rooms'), ids.toList());
  }

  Future<Set<String>> loadHiddenMessages() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_ns('hidden_msgs')) ?? const <String>[])
        .toSet();
  }

  Future<void> saveHiddenMessages(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final list = ids.toList();
    final trimmed = list.length > 2000 ? list.sublist(list.length - 2000) : list;
    await prefs.setStringList(_ns('hidden_msgs'), trimmed);
  }

  Future<List<CustomSticker>> loadStickers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ns('custom_stickers'));
    if (raw == null || raw.isEmpty) return const <CustomSticker>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <CustomSticker>[];
      return decoded
          .map(CustomSticker.fromJson)
          .whereType<CustomSticker>()
          .toList();
    } catch (_) {
      return const <CustomSticker>[];
    }
  }

  Future<void> saveStickers(List<CustomSticker> stickers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _ns('custom_stickers'),
      jsonEncode(stickers.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<String>> loadRecentStickers() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_ns('recent_stickers')) ?? const <String>[];
  }

  Future<void> saveRecentStickers(List<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_ns('recent_stickers'), ids);
  }

  Future<Map<String, String>> loadTranscripts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ns('voice_transcripts'));
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return <String, String>{};
      return decoded.map((k, v) => MapEntry<String, String>(k, v.toString()));
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> saveTranscripts(Map<String, String> cache) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ns('voice_transcripts'), jsonEncode(cache));
  }
}
