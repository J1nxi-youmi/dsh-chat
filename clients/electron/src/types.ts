export const CLIENT_PROTO = 1;

export type RegisterMode = 'invite' | 'open' | 'closed';

export interface HandshakeInfo {
  ok: true;
  server_name: string;
  proto: number;
  min_client: number;
  api: string;
  ws: string;
  register: RegisterMode;
}

export interface ServerProfile {
  host: string;
  serverName: string;
  proto: number;
  minClient: number;
  apiBase: string;
  wsUrl: string;
  register: RegisterMode;
  updatedAt: number;
}

export interface UserProfile {
  uid: number;
  role: 'admin' | 'member' | 'bot' | string;
  nickname: string;
  avatar_url: string;
  created_at: number;
}

export interface SessionData {
  uid: number;
  token: string;
  deviceId: string;
  user: UserProfile;
}

export interface DeviceItem {
  id: string;
  platform: string;
  device_name: string;
  last_seen_at: number;
  current: boolean;
}

export interface InviteItem {
  code: string;
  created_by: number;
  used_by: number | null;
  expires_at: number;
  created_at: number;
  status: string;
}

export interface BotAccountItem {
  uid: number;
  role: string;
  nickname: string;
  avatar_url: string;
  created_at: number;
  device_count: number;
}

export interface SearchUserResult extends UserProfile {
  friendship_status?: string;
}

export interface FriendItem {
  uid: number;
  nickname: string;
  avatar_url: string;
  role?: string;
  room_id?: string;
}

export interface FriendRequestItem {
  id: string | number;
  requester_uid: number;
  target_uid: number;
  note?: string;
  status: string;
  created_at: number;
  nickname?: string;
  avatar_url?: string;
  user?: UserProfile;
}

export interface FriendsOverview {
  friends: FriendItem[];
  incoming_requests: FriendRequestItem[];
  outgoing_requests: FriendRequestItem[];
}

export interface MessageAttachment {
  id: string;
  kind: 'image' | 'voice' | 'file' | 'video' | string;
  name?: string;
  mime?: string;
  size?: number;
  duration?: number;
}

export interface MessageDTO {
  id: string;
  room_id: string;
  seq: number;
  sender_uid: number;
  sender_nickname: string;
  sender_avatar_url: string;
  client_msg_id: string;
  reply_to_id: string | null;
  text: string;
  attachments: MessageAttachment[];
  created_at: number;
  edited_at: number | null;
  deleted_at: number | null;
  revoked: boolean;
  /** 本地乐观发送状态 */
  pending?: boolean;
  failed?: boolean;
}

export interface RoomItem {
  id: string;
  type: 'dm' | 'group' | string;
  title: string;
  avatar_url: string;
  peer_uid: number | null;
  my_role: string;
  last_seq: number;
  read_seq: number;
  unread_count: number;
  last_message: MessageDTO | string | null;
  updated_at: number;
}

export interface RoomMemberItem {
  uid: number;
  nickname: string;
  avatar_url: string;
  user_role: string;
  role: 'owner' | 'admin' | 'member' | string;
  joined_at: number;
}

export interface MediaUploadResult {
  ok: true;
  id: string;
  sha256: string;
  kind: string;
  name: string;
  mime: string;
  size: number;
  duration: number;
  url: string;
  created_at: number;
}

export type WsConnectionState = 'disconnected' | 'connecting' | 'connected';

export type WsIncomingEvent =
  | { type: 'auth.ok'; uid: number; role: string; device_id: string }
  | { type: 'auth.error'; error: string }
  | { type: 'pong'; ts?: number }
  | {
      type: 'msg.ack';
      client_msg_id: string;
      room_id: string;
      id: string;
      seq: number;
      duplicated: boolean;
    }
  | { type: 'msg.new'; room_id: string; message: MessageDTO }
  | {
      type: 'msg.revoke';
      room_id: string;
      id: string;
      seq: number;
      deleted_at: number;
      revoked_by: number;
    }
  | { type: 'read.sync'; room_id: string; uid: number; read_seq: number }
  | { type: 'profile.sync'; user: UserProfile };

export type ThemeMode = 'system' | 'light' | 'dark';

export interface AppPreferences {
  theme: ThemeMode;
  minimizeToTray: boolean;
}

export interface CustomStickerItem {
  id: string;
  mediaId: string;
  name: string;
  tags: string[];
  createdAt: number;
  lastUsedAt?: number;
}

export interface ReleaseAssetInfo {
  name: string;
  size: number;
  downloadUrl: string;
  sha256?: string;
}

export interface UpdateProgressInfo {
  phase: 'downloading' | 'verifying' | 'installing' | 'error';
  percent: number;
  receivedBytes?: number;
  totalBytes?: number;
  message: string;
}

export interface UpdateCheckResult {
  currentVersion: string;
  latestVersion: string;
  hasUpdate: boolean;
  publishedAt: string;
  releaseUrl: string;
  notes: string;
  installerAsset: ReleaseAssetInfo | null;
  portableAsset: ReleaseAssetInfo | null;
}

declare global {
  interface Window {
    qingyuAPI?: {
      storeGet: <T = unknown>(namespace: string, key: string) => Promise<T | null>;
      storeSet: (namespace: string, key: string, value: unknown) => Promise<boolean>;
      storeDelete: (namespace: string, key: string) => Promise<boolean>;
      getEnv: () => Promise<{
        platform: string;
        deviceName: string;
        appVersion: string;
        isDev: boolean;
      }>;
      setWindowMode: (mode: 'auth' | 'main') => Promise<boolean>;
      setMinimizeToTray: (enabled: boolean) => Promise<boolean>;
      isFocused: () => Promise<boolean>;
      openExternal: (url: string) => Promise<void>;
      saveMediaAs: (payload: {
        url: string;
        filename?: string;
      }) => Promise<{ ok: boolean; canceled?: boolean; filePath?: string; error?: string }>;
      notify: (payload: { title: string; body: string; roomId?: string }) => Promise<boolean>;
      onNotificationClick: (handler: (data: { roomId: string }) => void) => () => void;
      downloadAndInstallUpdate: (payload: {
        url: string;
        filename?: string;
        expectedSha256?: string;
      }) => Promise<{ ok: boolean; error?: string }>;
      onUpdateProgress: (handler: (data: UpdateProgressInfo) => void) => () => void;
    };
  }
}
