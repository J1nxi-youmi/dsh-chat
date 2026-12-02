class ServerInfo {
  const ServerInfo({
    required this.name,
    required this.host,
    required this.baseUri,
    required this.apiUri,
    required this.protocolVersion,
    this.isMock = false,
  });

  final String name;
  final String host;
  final Uri baseUri;
  final Uri apiUri;
  final String protocolVersion;
  final bool isMock;

  factory ServerInfo.mock() {
    final uri = Uri.parse('https://mock.qingyu.local');
    return ServerInfo(
      name: '青屿本地模拟服务器',
      host: 'mock.qingyu.local',
      baseUri: uri,
      apiUri: uri.resolve('/api'),
      protocolVersion: '1.0',
      isMock: true,
    );
  }
}

class AuthSession {
  const AuthSession({
    required this.host,
    required this.uid,
    required this.token,
    required this.displayName,
  });

  final String host;
  final String uid;
  final String token;
  final String displayName;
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
  });

  final String id;
  final String title;
  final ConversationType type;
  final String subtitle;
  final String lastMessagePreview;
  final DateTime lastMessageAt;
  final int unreadCount;

  Conversation copyWith({
    String? title,
    String? subtitle,
    String? lastMessagePreview,
    DateTime? lastMessageAt,
    int? unreadCount,
  }) {
    return Conversation(
      id: id,
      title: title ?? this.title,
      type: type,
      subtitle: subtitle ?? this.subtitle,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      unreadCount: unreadCount ?? this.unreadCount,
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
  final bool recalled;
  final String? recalledBy;
  final DateTime? recalledAt;

  ChatMessage copyWith({
    String? content,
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
      recalled: recalled ?? this.recalled,
      recalledBy: recalledBy ?? this.recalledBy,
      recalledAt: recalledAt ?? this.recalledAt,
    );
  }
}
