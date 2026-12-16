import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// 按 host 隔离的本地轻量状态缓存（会话消息、隐藏会话、隐藏消息、自定义表情包、语音转写结果）。
class HostLocalCache {
  HostLocalCache(this.host);

  final String host;

  static final Map<String, List<ChatMessage>> _memoryMessages =
      <String, List<ChatMessage>>{};

  static void clearMemoryCache() {
    _memoryMessages.clear();
  }

  String _ns(String key) => 'qy_host_${host.toLowerCase()}_$key';

  String _msgKey(String uid, String roomId) =>
      '${host.toLowerCase()}|$uid|$roomId';

  List<ChatMessage>? getMemoryMessages(String uid, String roomId) {
    final list = _memoryMessages[_msgKey(uid, roomId)];
    return list == null ? null : List<ChatMessage>.of(list);
  }

  void setMemoryMessages(String uid, String roomId, List<ChatMessage> messages) {
    final trimmed = messages.length > 200
        ? messages.sublist(messages.length - 200)
        : List<ChatMessage>.of(messages);
    _memoryMessages[_msgKey(uid, roomId)] = trimmed;
  }

  Future<List<ChatMessage>> loadCachedMessages(
    String uid,
    String roomId,
  ) async {
    final mem = getMemoryMessages(uid, roomId);
    if (mem != null) return mem;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ns('msgs_${uid}_$roomId'));
    if (raw == null || raw.isEmpty) return const <ChatMessage>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ChatMessage>[];
      final parsed = decoded
          .map(ChatMessage.fromJson)
          .whereType<ChatMessage>()
          .toList()
        ..sort((a, b) => a.seq.compareTo(b.seq));
      if (parsed.isNotEmpty) {
        setMemoryMessages(uid, roomId, parsed);
      }
      return parsed;
    } catch (_) {
      return const <ChatMessage>[];
    }
  }

  Future<void> saveCachedMessages(
    String uid,
    String roomId,
    List<ChatMessage> messages,
  ) async {
    final trimmed = messages.length > 200
        ? messages.sublist(messages.length - 200)
        : List<ChatMessage>.of(messages);
    setMemoryMessages(uid, roomId, trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _ns('msgs_${uid}_$roomId'),
      jsonEncode(trimmed.map((m) => m.toJson()).toList()),
    );
  }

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
