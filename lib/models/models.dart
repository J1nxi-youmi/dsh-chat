class ServerInfo {
  const ServerInfo({
    required this.name,
    required this.host,
    required this.baseUri,
    required this.apiUri,
    required this.wsUri,
    required this.protocolVersion,
    this.proto = 1,
    this.minClient = 1,
    this.registerMode = 'invite',
  });

  final String name;
  final String host;
  final Uri baseUri;
  final Uri apiUri;
  final Uri wsUri;
  final String protocolVersion;
  final int proto;
  final int minClient;
  final String registerMode;
}

class UserProfile {
  const UserProfile({
    required this.uid,
    required this.nickname,
    this.avatarUrl,
    this.role = 'member',
    this.createdAt,
    this.friendshipStatus,
  });

  final String uid;
  final String nickname;
  final String? avatarUrl;
  final String role;
  final DateTime? createdAt;
  final String? friendshipStatus;

  String get displayName => nickname.trim().isEmpty ? uid : nickname.trim();

  UserProfile copyWith({
    String? nickname,
    String? avatarUrl,
    bool clearAvatar = false,
    String? role,
    DateTime? createdAt,
    String? friendshipStatus,
  }) {
    return UserProfile(
      uid: uid,
      nickname: nickname ?? this.nickname,
      avatarUrl: clearAvatar ? null : (avatarUrl ?? this.avatarUrl),
      role: role ?? this.role,
      createdAt: createdAt ?? this.createdAt,
      friendshipStatus: friendshipStatus ?? this.friendshipStatus,
    );
  }
}

class AuthSession {
  const AuthSession({
    required this.host,
    required this.uid,
    required this.token,
    required this.displayName,
    this.avatarUrl,
  });

  final String host;
  final String uid;
  final String token;
  final String displayName;
  final String? avatarUrl;
}

enum ConversationType {
  dm,
  group,
}

class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    required this.type,
    required this.subtitle,
    required this.lastMessagePreview,
    required this.lastMessageAt,
    this.unreadCount = 0,
    this.avatarUrl,
    this.peerUid,
    this.myRole = 'member',
    this.lastSeq = 0,
    this.readSeq = 0,
  });

  final String id;
  final String title;
  final ConversationType type;
  final String subtitle;
  final String lastMessagePreview;
  final DateTime lastMessageAt;
  final int unreadCount;
  final String? avatarUrl;
  final int? peerUid;
  final String myRole;
  final int lastSeq;
  final int readSeq;

  Conversation copyWith({
    String? title,
    String? subtitle,
    String? lastMessagePreview,
    DateTime? lastMessageAt,
    int? unreadCount,
    String? avatarUrl,
    int? peerUid,
    String? myRole,
    int? lastSeq,
    int? readSeq,
  }) {
    return Conversation(
      id: id,
      title: title ?? this.title,
      type: type,
      subtitle: subtitle ?? this.subtitle,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      unreadCount: unreadCount ?? this.unreadCount,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      peerUid: peerUid ?? this.peerUid,
      myRole: myRole ?? this.myRole,
      lastSeq: lastSeq ?? this.lastSeq,
      readSeq: readSeq ?? this.readSeq,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'type': type.name,
        'subtitle': subtitle,
        'lastMessagePreview': lastMessagePreview,
        'lastMessageAt': lastMessageAt.millisecondsSinceEpoch,
        'unreadCount': unreadCount,
        'avatarUrl': avatarUrl,
        'peerUid': peerUid,
        'myRole': myRole,
        'lastSeq': lastSeq,
        'readSeq': readSeq,
      };

  static Conversation? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = (raw['id'] ?? '').toString();
    if (id.isEmpty) return null;
    final typeRaw = (raw['type'] ?? '').toString();
    final type =
        typeRaw == 'group' ? ConversationType.group : ConversationType.dm;
    final ts = (raw['lastMessageAt'] as num?)?.toInt() ?? 0;
    return Conversation(
      id: id,
      title: (raw['title'] ?? id).toString(),
      type: type,
      subtitle: (raw['subtitle'] ?? '').toString(),
      lastMessagePreview: (raw['lastMessagePreview'] ?? '').toString(),
      lastMessageAt: DateTime.fromMillisecondsSinceEpoch(ts),
      unreadCount: (raw['unreadCount'] as num?)?.toInt() ?? 0,
      avatarUrl: raw['avatarUrl']?.toString(),
      peerUid: (raw['peerUid'] as num?)?.toInt(),
      myRole: (raw['myRole'] ?? 'member').toString(),
      lastSeq: (raw['lastSeq'] as num?)?.toInt() ?? 0,
      readSeq: (raw['readSeq'] as num?)?.toInt() ?? 0,
    );
  }
}

class MessageAttachment {
  const MessageAttachment({
    required this.id,
    required this.kind,
    this.name,
    this.mime,
    this.size,
    this.duration,
  });

  final String id;
  final String kind;
  final String? name;
  final String? mime;
  final int? size;
  final double? duration;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'kind': kind,
        if (name != null) 'name': name,
        if (mime != null) 'mime': mime,
        if (size != null) 'size': size,
        if (duration != null) 'duration': duration,
      };

  static MessageAttachment? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    final kind = (raw['kind'] ?? 'file').toString();
    if (id.isEmpty) return null;
    return MessageAttachment(
      id: id,
      kind: kind,
      name: raw['name']?.toString(),
      mime: raw['mime']?.toString(),
      size: raw['size'] is num ? (raw['size'] as num).toInt() : null,
      duration:
          raw['duration'] is num ? (raw['duration'] as num).toDouble() : null,
    );
  }
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.seq,
    required this.senderId,
    required this.senderName,
    required this.content,
    required this.createdAt,
    required this.isMine,
    this.senderAvatarUrl,
    this.replyToId,
    this.attachments = const <MessageAttachment>[],
    this.recalled = false,
    this.recalledBy,
    this.recalledAt,
  });

  final String id;
  final String conversationId;
  final int seq;
  final String senderId;
  final String senderName;
  final String content;
  final DateTime createdAt;
  final bool isMine;
  final String? senderAvatarUrl;
  final String? replyToId;
  final List<MessageAttachment> attachments;
  final bool recalled;
  final String? recalledBy;
  final DateTime? recalledAt;

  ChatMessage copyWith({
    String? content,
    String? senderAvatarUrl,
    String? replyToId,
    List<MessageAttachment>? attachments,
    bool? recalled,
    String? recalledBy,
    DateTime? recalledAt,
  }) {
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      seq: seq,
      senderId: senderId,
      senderName: senderName,
      content: content ?? this.content,
      createdAt: createdAt,
      isMine: isMine,
      senderAvatarUrl: senderAvatarUrl ?? this.senderAvatarUrl,
      replyToId: replyToId ?? this.replyToId,
      attachments: attachments ?? this.attachments,
      recalled: recalled ?? this.recalled,
      recalledBy: recalledBy ?? this.recalledBy,
      recalledAt: recalledAt ?? this.recalledAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'conversationId': conversationId,
        'seq': seq,
        'senderId': senderId,
        'senderName': senderName,
        'content': content,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'isMine': isMine,
        if (senderAvatarUrl != null) 'senderAvatarUrl': senderAvatarUrl,
        if (replyToId != null) 'replyToId': replyToId,
        'attachments': attachments.map((a) => a.toJson()).toList(),
        'recalled': recalled,
        if (recalledBy != null) 'recalledBy': recalledBy,
        if (recalledAt != null) 'recalledAt': recalledAt!.millisecondsSinceEpoch,
      };

  static ChatMessage? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    final conversationId = (raw['conversationId'] ?? '').toString();
    if (id.isEmpty || conversationId.isEmpty) return null;
    final attRaw = raw['attachments'];
    final attachments = attRaw is List
        ? attRaw
            .map(MessageAttachment.fromJson)
            .whereType<MessageAttachment>()
            .toList()
        : const <MessageAttachment>[];
    final createdMs = raw['createdAt'] is num
        ? (raw['createdAt'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    final recalledMs =
        raw['recalledAt'] is num ? (raw['recalledAt'] as num).toInt() : null;
    return ChatMessage(
      id: id,
      conversationId: conversationId,
      seq: raw['seq'] is num ? (raw['seq'] as num).toInt() : 0,
      senderId: (raw['senderId'] ?? '').toString(),
      senderName: (raw['senderName'] ?? '').toString(),
      content: (raw['content'] ?? '').toString(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdMs),
      isMine: raw['isMine'] == true,
      senderAvatarUrl: raw['senderAvatarUrl']?.toString(),
      replyToId: raw['replyToId']?.toString(),
      attachments: attachments,
      recalled: raw['recalled'] == true,
      recalledBy: raw['recalledBy']?.toString(),
      recalledAt: recalledMs != null
          ? DateTime.fromMillisecondsSinceEpoch(recalledMs)
          : null,
    );
  }
}

class FriendRequestItem {
  const FriendRequestItem({
    required this.id,
    required this.requesterUid,
    required this.targetUid,
    required this.nickname,
    this.avatarUrl,
    this.note,
    required this.status,
  });

  final String id;
  final int requesterUid;
  final int targetUid;
  final String nickname;
  final String? avatarUrl;
  final String? note;
  final String status;
}

class FriendsOverview {
  const FriendsOverview({
    this.friends = const <UserProfile>[],
    this.incomingRequests = const <FriendRequestItem>[],
  });

  final List<UserProfile> friends;
  final List<FriendRequestItem> incomingRequests;
}

class RoomMember {
  const RoomMember({
    required this.uid,
    required this.nickname,
    this.avatarUrl,
    required this.role,
    required this.userRole,
  });

  final int uid;
  final String nickname;
  final String? avatarUrl;
  final String role;
  final String userRole;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'uid': uid,
        'nickname': nickname,
        'avatarUrl': avatarUrl,
        'role': role,
        'userRole': userRole,
      };

  static RoomMember? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final uid = (raw['uid'] as num?)?.toInt() ?? 0;
    if (uid <= 0) return null;
    return RoomMember(
      uid: uid,
      nickname: (raw['nickname'] ?? '$uid').toString(),
      avatarUrl: raw['avatarUrl']?.toString(),
      role: (raw['role'] ?? 'member').toString(),
      userRole: (raw['userRole'] ?? 'member').toString(),
    );
  }
}

class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.platform,
    required this.deviceName,
    required this.lastSeenAt,
    required this.current,
  });

  final String id;
  final String platform;
  final String deviceName;
  final DateTime lastSeenAt;
  final bool current;
}

class InviteCodeItem {
  const InviteCodeItem({
    required this.code,
    required this.status,
    required this.expiresAt,
    this.usedBy,
  });

  final String code;
  final String status;
  final DateTime expiresAt;
  final int? usedBy;
}

class BotAccount {
  const BotAccount({
    required this.uid,
    required this.nickname,
    this.avatarUrl,
    this.deviceCount = 0,
  });

  final int uid;
  final String nickname;
  final String? avatarUrl;
  final int deviceCount;
}

class BotCreatedResult {
  const BotCreatedResult({
    required this.bot,
    required this.token,
    this.password,
  });

  final BotAccount bot;
  final String token;
  final String? password;
}

class CustomSticker {
  const CustomSticker({
    required this.id,
    required this.mediaId,
    required this.name,
    required this.createdAt,
  });

  final String id;
  final String mediaId;
  final String name;
  final int createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'mediaId': mediaId,
        'name': name,
        'createdAt': createdAt,
      };

  static CustomSticker? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = (raw['id'] ?? '').toString();
    final mediaId = (raw['mediaId'] ?? '').toString();
    if (id.isEmpty || mediaId.isEmpty) return null;
    return CustomSticker(
      id: id,
      mediaId: mediaId,
      name: (raw['name'] ?? '表情').toString(),
      createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
    );
  }
}
