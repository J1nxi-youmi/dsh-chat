import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';

/// 按 host 隔离的本地轻量状态缓存（会话消息、隐藏会话、隐藏消息、自定义表情包、语音转写结果）。
class HostLocalCache {
  HostLocalCache(this.host);

  final String host;

  static final Map<String, List<ChatMessage>> _memoryMessages =
      <String, List<ChatMessage>>{};
  static final Map<String, List<Conversation>> _memoryConversations =
      <String, List<Conversation>>{};
  static final Map<String, List<RoomMember>> _memoryRoomMembers =
      <String, List<RoomMember>>{};

  static void clearMemoryCache() {
    _memoryMessages.clear();
    _memoryConversations.clear();
    _memoryRoomMembers.clear();
  }

  String _ns(String key) => 'qy_host_${host.toLowerCase()}_$key';

  String _convKey(String uid) => '${host.toLowerCase()}|$uid';

  String _membersKey(String roomId) => '${host.toLowerCase()}|$roomId';

  String _msgKey(String uid, String roomId) =>
      '${host.toLowerCase()}|$uid|$roomId';

  List<RoomMember>? getMemoryRoomMembers(String roomId) {
    final list = _memoryRoomMembers[_membersKey(roomId)];
    return list == null ? null : List<RoomMember>.of(list);
  }

  void setMemoryRoomMembers(String roomId, List<RoomMember> members) {
    _memoryRoomMembers[_membersKey(roomId)] = List<RoomMember>.of(members);
  }

  Future<List<RoomMember>> loadCachedRoomMembers(String roomId) async {
    final mem = getMemoryRoomMembers(roomId);
    if (mem != null) return mem;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ns('members_$roomId'));
    if (raw == null || raw.isEmpty) return const <RoomMember>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <RoomMember>[];
      final parsed = decoded
          .map(RoomMember.fromJson)
          .whereType<RoomMember>()
          .toList();
      if (parsed.isNotEmpty) {
        setMemoryRoomMembers(roomId, parsed);
      }
      return parsed;
    } catch (_) {
      return const <RoomMember>[];
    }
  }

  Future<void> saveCachedRoomMembers(
    String roomId,
    List<RoomMember> members,
  ) async {
    setMemoryRoomMembers(roomId, members);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _ns('members_$roomId'),
      jsonEncode(members.map((m) => m.toJson()).toList()),
    );
  }

  List<Conversation>? getMemoryConversations(String uid) {
    final list = _memoryConversations[_convKey(uid)];
    return list == null ? null : List<Conversation>.of(list);
  }

  void setMemoryConversations(String uid, List<Conversation> items) {
    _memoryConversations[_convKey(uid)] = List<Conversation>.of(items);
  }

  Future<List<Conversation>> loadCachedConversations(String uid) async {
    final mem = getMemoryConversations(uid);
    if (mem != null) return mem;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_ns('convs_$uid'));
    if (raw == null || raw.isEmpty) return const <Conversation>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <Conversation>[];
      final parsed = decoded
          .map(Conversation.fromJson)
          .whereType<Conversation>()
          .toList();
      if (parsed.isNotEmpty) {
        setMemoryConversations(uid, parsed);
      }
      return parsed;
    } catch (_) {
      return const <Conversation>[];
    }
  }

  Future<void> saveCachedConversations(
    String uid,
    List<Conversation> items,
  ) async {
    setMemoryConversations(uid, items);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _ns('convs_$uid'),
      jsonEncode(items.map((c) => c.toJson()).toList()),
    );
  }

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
