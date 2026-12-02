import '../models/models.dart';

/// 青屿 IM 统一后端接口，隔离本地模拟后端与真实 HTTP/WebSocket 后端。
abstract class QingyuBackend {
  ServerInfo get serverInfo;

  AuthSession? get currentSession;

  /// 当收到新消息、撤回事件或会话列表变化时触发通知。
  Stream<void> get updates;

  Future<AuthSession> login({
    required String uid,
    required String password,
  });

  Future<void> restoreSession(AuthSession session);

  Future<void> logout();

  Future<List<Conversation>> fetchConversations();

  Future<List<ChatMessage>> fetchMessages(String conversationId);

  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String content,
  });

  /// 撤回指定 seq 的消息，保留占位记录且不破坏 seq 连续性。
  Future<ChatMessage> recallMessage({
    required String conversationId,
    required int seq,
  });

  void dispose();
}
