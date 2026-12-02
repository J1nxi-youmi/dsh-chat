class ServerInfo {
  const ServerInfo({
    required this.name,
    required this.host,
    required this.baseUri,
    required this.apiUri,
    required this.protocolVersion,
  });

  final String name;
  final String host;
  final Uri baseUri;
  final Uri apiUri;
  final String protocolVersion;
}

class UserProfile {
  const UserProfile({
    required this.uid,
    required this.nickname,
    this.avatarUrl,
    this.role = 'user',
  });

  final String uid;
  final String nickname;
  final String? avatarUrl;
  final String role;

  String get displayName => nickname.trim().isEmpty ? uid : nickname.trim();

  UserProfile copyWith({
    String? nickname,
    String? avatarUrl,
    bool clearAvatar = false,
    String? role,
  }) {
    return UserProfile(
      uid: uid,
      nickname: nickname ?? this.nickname,
      avatarUrl: clearAvatar ? null : (avatarUrl ?? this.avatarUrl),
      role: role ?? this.role,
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
  });

  final String id;
  final String title;
  final ConversationType type;
  final String subtitle;
  final String lastMessagePreview;
  final DateTime lastMessageAt;
  final int unreadCount;
  final String? avatarUrl;

  Conversation copyWith({
    String? title,
    String? subtitle,
    String? lastMessagePreview,
    DateTime? lastMessageAt,
    int? unreadCount,
    String? avatarUrl,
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
  final bool recalled;
  final String? recalledBy;
  final DateTime? recalledAt;

  ChatMessage copyWith({
    String? content,
    String? senderAvatarUrl,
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
      recalled: recalled ?? this.recalled,
      recalledBy: recalledBy ?? this.recalledBy,
      recalledAt: recalledAt ?? this.recalledAt,
    );
  }
}
