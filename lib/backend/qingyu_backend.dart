import '../models/models.dart';

/// 服务端明确返回 401（Token 被吊销/改密/过期）时抛出，用于自动恢复会话失败后退回登录页。
class UnauthorizedException implements Exception {
  const UnauthorizedException([this.message = '登录凭证已失效，请重新登录']);

  final String message;

  @override
  String toString() => message;
}

/// 青屿 IM v2.3 统一后端接口。
abstract class QingyuBackend {
  ServerInfo get serverInfo;

  AuthSession? get currentSession;

  UserProfile? get currentProfile;

  /// 当收到新消息、撤回事件、已读同步、资料更新或会话列表变化时触发通知。
  Stream<void> get updates;

  /// 将服务端返回的头像等相对/绝对 URL 解析为可访问的同源 URL。
  String? resolveMediaUrl(String? rawUrl);

  /// 构造带鉴权 token 的富媒体访问 URL（用于图片预览与附件下载）。
  String resolveProtectedMediaUrl(String mediaId);

  Future<AuthSession> login({
    required String uid,
    required String password,
  });

  Future<AuthSession> register({
    required String nickname,
    required String password,
    String? inviteCode,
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

  Future<List<ChatMessage>> fetchMessages(
    String conversationId, {
    int sinceSeq = 0,
    int limit = 100,
  });

  Future<ChatMessage> sendMessage({
    required String conversationId,
    required String content,
    String? replyToId,
    List<MessageAttachment> attachments = const <MessageAttachment>[],
  });

  /// 撤回指定 seq 的消息，保留占位记录且不破坏 seq 连续性。
  Future<ChatMessage> recallMessage({
    required String conversationId,
    required int seq,
  });

  /// 推进已读游标并触发多端已读同步。
  Future<void> markRoomRead({
    required String conversationId,
    required int readSeq,
  });

  /// 上传富媒体附件（图片/语音/文件）。
  Future<MessageAttachment> uploadMedia({
    required List<int> bytes,
    required String filename,
    required String kind,
    String contentType = 'application/octet-stream',
    double duration = 0,
  });

  /// 语音转文字（调用服务端 POST /api/transcribe）。
  Future<String> transcribeMedia(String mediaId);

  /// 按 UID 精确搜索用户。
  Future<UserProfile?> searchUser(int uid);

  /// 获取好友与待处理好友申请。
  Future<FriendsOverview> fetchFriends();

  /// 发送好友申请（若对方已申请则自动互加并返回 roomId）。
  Future<String?> sendFriendRequest(int targetUid, {String? note});

  Future<String?> acceptFriendRequest(String requestId);

  Future<void> rejectFriendRequest(String requestId);

  /// 删除好友关系。
  Future<void> deleteFriend(int targetUid);

  /// 创建或获取私聊房间。
  Future<String> createDm(int targetUid);

  /// 创建群聊房间。
  Future<String> createGroup({
    required String title,
    List<int> memberUids = const <int>[],
  });

  /// 获取会话/群聊成员列表。
  Future<List<RoomMember>> fetchRoomMembers(String roomId);

  /// 向已有群聊添加成员。
  Future<List<RoomMember>> addGroupMembers(String roomId, List<int> memberUids);

  /// 群主移出成员或成员（含群主）退群。
  Future<void> removeGroupMember(String roomId, int targetUid);

  /// 修改群聊名称（群主/管理员）。
  Future<String> updateGroupTitle(String roomId, String title);

  /// 上传更换群聊头像（群主/管理员），返回新的 avatar_url。
  Future<String> uploadGroupAvatar({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String contentType,
  });

  /// 解散群聊（仅群主）。
  Future<void> dissolveGroup(String roomId);

  /// 转让群主（仅群主）。
  Future<void> transferGroupOwner(String roomId, int targetUid);

  /// 设置或取消群管理员（仅群主，role = 'admin' | 'member'）。
  Future<void> updateGroupMemberRole(String roomId, int targetUid, String role);

  /// 设备列表与吊销。
  Future<List<DeviceInfo>> fetchDevices();

  Future<void> revokeDevice(String deviceId);

  /// 管理员邀请码管理（仅 uid=10001 & role='admin'）。
  Future<List<InviteCodeItem>> fetchInvites();

  Future<InviteCodeItem> createInvite({int expiresInHours = 72});

  Future<void> deleteInvite(String code);

  /// 管理员 Bot 账号管理（仅 uid=10001 & role='admin'）。
  Future<List<BotAccount>> fetchBots();

  Future<BotCreatedResult> createBot(String nickname, {String? password});

  Future<BotAccount> updateBotNickname(int botUid, String nickname);

  Future<BotAccount> uploadBotAvatar({
    required int botUid,
    required List<int> bytes,
    required String filename,
    required String contentType,
  });

  Future<String> issueBotToken(int botUid, {String? deviceName});

  Future<void> deleteBot(int botUid);

  void dispose();
}
