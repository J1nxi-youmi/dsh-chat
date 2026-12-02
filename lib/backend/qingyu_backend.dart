import '../models/models.dart';

/// 青屿 IM 统一后端接口。
abstract class QingyuBackend {
  ServerInfo get serverInfo;

  AuthSession? get currentSession;

  UserProfile? get currentProfile;

  /// 当收到新消息、撤回事件、资料更新或会话列表变化时触发通知。
  Stream<void> get updates;

  /// 将服务端返回的头像等相对/绝对 URL 解析为可访问的同源 URL。
  String? resolveMediaUrl(String? rawUrl);

  Future<AuthSession> login({
    required String uid,
    required String password,
  });

  Future<void> restoreSession(AuthSession session);

  Future<void> logout();

  Future<void> changePassword({
    required String oldPassword,
    required String newPassword,
  });

  Future<UserProfile> fetchProfile();

  Future<UserProfile> updateNickname(String nickname);

  Future<UserProfile> uploadAvatar({
    required List<int> bytes,
    required String filename,
    required String contentType,
  });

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
