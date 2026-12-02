import {
  CLIENT_PROTO,
  type BotAccountItem,
  type DeviceItem,
  type FriendsOverview,
  type HandshakeInfo,
  type InviteItem,
  type MediaUploadResult,
  type MessageAttachment,
  type MessageDTO,
  type RegisterMode,
  type RoomItem,
  type RoomMemberItem,
  type SearchUserResult,
  type ServerProfile,
  type UserProfile,
} from '../types';

export class ApiError extends Error {
  status: number;
  constructor(message: string, status = 0) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
  }
}

export type HandshakeErrorKind = 'network' | 'invalid_server' | 'proto_mismatch' | 'invalid_input';

export class HandshakeError extends Error {
  kind: HandshakeErrorKind;
  constructor(kind: HandshakeErrorKind, message: string) {
    super(message);
    this.name = 'HandshakeError';
    this.kind = kind;
  }
}

const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]']);

/**
 * 规范化用户输入的服务器地址：
 * - 自动补 https://
 * - 拒绝 http://（localhost / 127.0.0.1 在开发调试模式下放行）
 */
export function normalizeServerInput(rawInput: string, allowInsecureLocal = false): URL {
  const trimmed = rawInput.trim();
  if (!trimmed) {
    throw new HandshakeError('invalid_input', '请输入服务器域名');
  }

  let candidate = trimmed;
  const hasScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(candidate);
  if (!hasScheme) {
    candidate = `https://${candidate}`;
  }

  let parsed: URL;
  try {
    parsed = new URL(candidate);
  } catch {
    throw new HandshakeError('invalid_input', '服务器地址格式不正确，请输入有效域名');
  }

  if (parsed.protocol === 'http:') {
    const isLocal = LOCAL_HOSTS.has(parsed.hostname.toLowerCase());
    if (!allowInsecureLocal || !isLocal) {
      throw new HandshakeError('invalid_input', '仅支持 HTTPS 服务器地址');
    }
  } else if (parsed.protocol !== 'https:') {
    throw new HandshakeError('invalid_input', '仅支持 HTTPS 协议');
  }

  if (!parsed.hostname) {
    throw new HandshakeError('invalid_input', '请输入有效的服务器域名');
  }

  return new URL(parsed.origin);
}

/**
 * 执行 GET /api/handshake（5 秒超时 + 同源校验 + proto 版本校验）
 */
export async function performHandshake(
  rawInput: string,
  allowInsecureLocal = false,
): Promise<ServerProfile> {
  const targetUrl = normalizeServerInput(rawInput, allowInsecureLocal);
  const handshakeUrl = `${targetUrl.origin}/api/handshake`;

  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 5000);

  let response: Response;
  try {
    response = await fetch(handshakeUrl, {
      method: 'GET',
      headers: { Accept: 'application/json' },
      signal: controller.signal,
    });
  } catch {
    throw new HandshakeError('network', '连不上这台服务器，检查地址或网络');
  } finally {
    window.clearTimeout(timer);
  }

  if (!response.ok) {
    if (response.status === 429) {
      throw new HandshakeError('network', '请求过于频繁，请稍后再试');
    }
    throw new HandshakeError('network', '连不上这台服务器，检查地址或网络');
  }

  let data: Partial<HandshakeInfo>;
  try {
    data = (await response.json()) as Partial<HandshakeInfo>;
  } catch {
    throw new HandshakeError('invalid_server', '这个地址不是青屿服务器');
  }

  if (
    data.ok !== true ||
    typeof data.proto !== 'number' ||
    typeof data.min_client !== 'number' ||
    typeof data.api !== 'string' ||
    typeof data.ws !== 'string'
  ) {
    throw new HandshakeError('invalid_server', '这个地址不是青屿服务器');
  }

  // 同源校验：api 与 ws 必须与请求域名同源，防止被中间人劫持
  let apiUrl: URL;
  let wsUrl: URL;
  try {
    apiUrl = new URL(data.api);
    wsUrl = new URL(data.ws);
  } catch {
    throw new HandshakeError('invalid_server', '这个地址不是青屿服务器');
  }

  if (apiUrl.origin !== targetUrl.origin || wsUrl.host !== targetUrl.host) {
    throw new HandshakeError('invalid_server', '这个地址不是青屿服务器');
  }

  const expectedWsProto = targetUrl.protocol === 'https:' ? 'wss:' : 'ws:';
  if (wsUrl.protocol !== expectedWsProto) {
    throw new HandshakeError('invalid_server', '这个地址不是青屿服务器');
  }

  if (data.min_client > CLIENT_PROTO) {
    throw new HandshakeError('proto_mismatch', '服务器版本不匹配，请升级客户端');
  }

  const registerMode: RegisterMode =
    data.register === 'open' || data.register === 'closed' || data.register === 'invite'
      ? data.register
      : 'invite';

  return {
    host: targetUrl.host,
    serverName: typeof data.server_name === 'string' && data.server_name.trim() ? data.server_name.trim() : '青屿',
    proto: data.proto,
    minClient: data.min_client,
    apiBase: apiUrl.origin,
    wsUrl: wsUrl.toString(),
    register: registerMode,
    updatedAt: Date.now(),
  };
}

export class QingyuApiClient {
  readonly baseUrl: string;
  private token: string | null;

  constructor(baseUrl: string, token: string | null = null) {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.token = token;
  }

  setToken(token: string | null): void {
    this.token = token;
  }

  resolveUrl(pathOrUrl: string): string {
    if (!pathOrUrl) return '';
    if (/^https?:\/\//i.test(pathOrUrl)) return pathOrUrl;
    const normalized = pathOrUrl.startsWith('/') ? pathOrUrl : `/${pathOrUrl}`;
    return `${this.baseUrl}${normalized}`;
  }

  resolveMediaUrl(mediaId: string): string {
    const tokenParam = this.token ? `?token=${encodeURIComponent(this.token)}` : '';
    return `${this.baseUrl}/api/media/${encodeURIComponent(mediaId)}${tokenParam}`;
  }

  private async request<T>(
    method: string,
    path: string,
    options?: { body?: unknown; rawBody?: BodyInit; headers?: Record<string, string> },
  ): Promise<T> {
    const headers: Record<string, string> = {
      Accept: 'application/json',
      ...(options?.headers ?? {}),
    };
    if (this.token) {
      headers.Authorization = `Bearer ${this.token}`;
    }

    let body: BodyInit | undefined = options?.rawBody;
    if (options?.body !== undefined) {
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify(options.body);
    }

    let res: Response;
    try {
      res = await fetch(`${this.baseUrl}${path}`, {
        method,
        headers,
        body,
      });
    } catch {
      throw new ApiError('网络请求失败，请检查网络连接', 0);
    }

    let json: Record<string, unknown> | null = null;
    try {
      json = (await res.json()) as Record<string, unknown>;
    } catch {
      json = null;
    }

    if (!res.ok || (json && json.ok === false)) {
      const message =
        (json && typeof json.error === 'string' && json.error) ||
        `请求失败 (${res.status})`;
      throw new ApiError(message, res.status);
    }

    return (json ?? {}) as T;
  }

  // ---- 认证、设备与资料 ----

  async login(payload: {
    uid: number;
    password: string;
    platform?: string;
    device_name?: string;
  }): Promise<{ ok: true; uid: number; token: string; device_id: string; user: UserProfile }> {
    return this.request('POST', '/api/auth/login', { body: payload });
  }

  async register(payload: {
    nickname: string;
    password: string;
    invite_code?: string;
    platform?: string;
    device_name?: string;
  }): Promise<{ ok: true; uid: number; token: string; device_id: string; user: UserProfile }> {
    return this.request('POST', '/api/auth/register', { body: payload });
  }

  async logout(): Promise<{ ok: true }> {
    return this.request('POST', '/api/auth/logout');
  }

  async changePassword(oldPassword: string, newPassword: string): Promise<{ ok: true; message?: string }> {
    return this.request('POST', '/api/auth/password', {
      body: { old_password: oldPassword, new_password: newPassword },
    });
  }

  async getDevices(): Promise<{ items: DeviceItem[] }> {
    return this.request('GET', '/api/devices');
  }

  async revokeDevice(deviceId: string): Promise<{ ok: true }> {
    return this.request('DELETE', `/api/devices/${encodeURIComponent(deviceId)}`);
  }

  async getMe(): Promise<UserProfile> {
    return this.request('GET', '/api/me');
  }

  async updateNickname(nickname: string): Promise<UserProfile> {
    return this.request('PATCH', '/api/me', { body: { nickname } });
  }

  async uploadAvatar(file: File): Promise<UserProfile> {
    const form = new FormData();
    form.append('file', file, file.name);
    return this.request('POST', '/api/me/avatar', { rawBody: form });
  }

  // ---- 管理员邀请码 ----

  async listInvites(): Promise<{ items: InviteItem[] }> {
    return this.request('GET', '/api/admin/invites');
  }

  async createInvite(expiresInHours = 72): Promise<InviteItem & { ok: true }> {
    return this.request('POST', '/api/admin/invites', {
      body: { expires_in_hours: expiresInHours },
    });
  }

  async deleteInvite(code: string): Promise<{ ok: true }> {
    return this.request('DELETE', `/api/admin/invites/${encodeURIComponent(code)}`);
  }

  // ---- 管理员 Bot 账号管理 ----

  async listBots(): Promise<{ items: BotAccountItem[] }> {
    return this.request('GET', '/api/admin/bots');
  }

  async createBot(
    nickname: string,
    password?: string,
  ): Promise<{
    ok: true;
    bot: BotAccountItem;
    password: string;
    device_id: string;
    token: string;
  }> {
    return this.request('POST', '/api/admin/bots', {
      body: { nickname, password: password || undefined },
    });
  }

  async updateBotNickname(uid: number, nickname: string): Promise<{ ok: true; bot: BotAccountItem }> {
    return this.request('PATCH', `/api/admin/bots/${uid}`, {
      body: { nickname },
    });
  }

  async uploadBotAvatar(uid: number, file: File): Promise<{ ok: true; bot: BotAccountItem }> {
    const form = new FormData();
    form.append('file', file, file.name);
    return this.request('POST', `/api/admin/bots/${uid}/avatar`, { rawBody: form });
  }

  async issueBotToken(
    uid: number,
    deviceName?: string,
  ): Promise<{ ok: true; uid: number; device_id: string; token: string }> {
    return this.request('POST', `/api/admin/bots/${uid}/token`, {
      body: { device_name: deviceName || undefined },
    });
  }

  async deleteBot(uid: number): Promise<{ ok: true; uid: number }> {
    return this.request('DELETE', `/api/admin/bots/${uid}`);
  }

  // ---- 搜索与好友 ----

  async searchUser(uid: number): Promise<{ user: SearchUserResult | null }> {
    return this.request('GET', `/api/users/search?uid=${encodeURIComponent(String(uid))}`);
  }

  async getFriends(): Promise<FriendsOverview> {
    return this.request('GET', '/api/friends');
  }

  async sendFriendRequest(
    targetUid: number,
    note?: string,
  ): Promise<{ ok: true; id: string | number; status: string; room_id?: string }> {
    return this.request('POST', '/api/friends/request', {
      body: { target_uid: targetUid, note: note || undefined },
    });
  }

  async acceptFriendRequest(payload: {
    request_id?: string | number;
    requester_uid?: number;
  }): Promise<{ ok: true; id: string | number; status: string; room_id?: string }> {
    return this.request('POST', '/api/friends/accept', { body: payload });
  }

  async rejectFriendRequest(requestId: string | number): Promise<{ ok: true }> {
    return this.request('POST', '/api/friends/reject', { body: { request_id: requestId } });
  }

  // ---- 会话、消息与已读 ----

  async getRooms(): Promise<{ items: RoomItem[] }> {
    return this.request('GET', '/api/rooms');
  }

  async createDm(targetUid: number): Promise<{ id: string; type: string; created: boolean }> {
    return this.request('POST', '/api/rooms/dm', { body: { target_uid: targetUid } });
  }

  async createGroup(
    title: string,
    memberUids: number[],
  ): Promise<{ id: string; gid: number; type: string; title: string; member_uids: number[] }> {
    return this.request('POST', '/api/rooms/group', {
      body: { title, member_uids: memberUids },
    });
  }

  async getRoomMembers(
    roomId: string,
  ): Promise<{ room_id: string; type: string; title: string; items: RoomMemberItem[] }> {
    return this.request('GET', `/api/rooms/${encodeURIComponent(roomId)}/members`);
  }

  async addGroupMembers(
    roomId: string,
    memberUids: number[],
  ): Promise<{ ok: true; room_id: string; added_uids: number[]; items: RoomMemberItem[] }> {
    return this.request('POST', `/api/rooms/${encodeURIComponent(roomId)}/members`, {
      body: { member_uids: memberUids },
    });
  }

  async removeGroupMember(
    roomId: string,
    targetUid: number,
  ): Promise<{ ok: true; room_id: string; removed_uid: number }> {
    return this.request(
      'DELETE',
      `/api/rooms/${encodeURIComponent(roomId)}/members/${encodeURIComponent(String(targetUid))}`,
    );
  }

  async markRead(roomId: string, readSeq: number): Promise<{ ok: true; room_id: string; uid: number; read_seq: number }> {
    return this.request('POST', `/api/rooms/${encodeURIComponent(roomId)}/read`, {
      body: { read_seq: readSeq },
    });
  }

  async fetchMessages(
    roomId: string,
    sinceSeq = 0,
    limit = 100,
  ): Promise<{ items: MessageDTO[]; has_more: boolean }> {
    return this.request(
      'GET',
      `/api/rooms/${encodeURIComponent(roomId)}/messages?since_seq=${sinceSeq}&limit=${limit}`,
    );
  }

  async sendMessage(
    roomId: string,
    payload: {
      client_msg_id: string;
      text: string;
      reply_to_id?: string | null;
      attachments?: MessageAttachment[];
    },
  ): Promise<{ ok: true; seq: number; duplicated: boolean; message: MessageDTO }> {
    return this.request('POST', `/api/rooms/${encodeURIComponent(roomId)}/messages`, {
      body: payload,
    });
  }

  async revokeMessage(
    roomId: string,
    idOrSeq: string | number,
  ): Promise<{ ok: true; id: string; room_id: string; seq: number; deleted_at: number; revoked_by: number }> {
    return this.request(
      'POST',
      `/api/rooms/${encodeURIComponent(roomId)}/messages/${encodeURIComponent(String(idOrSeq))}/revoke`,
    );
  }

  // ---- 富媒体 ----

  async uploadMedia(
    file: File,
    kind: 'image' | 'voice' | 'file' | 'video' = 'file',
    duration = 0,
  ): Promise<MediaUploadResult> {
    const form = new FormData();
    form.append('file', file, file.name);
    const query = new URLSearchParams({
      kind,
      name: file.name,
      duration: String(duration),
    });
    return this.request('POST', `/api/media?${query.toString()}`, { rawBody: form });
  }

  async transcribeMedia(mediaId: string): Promise<{ ok: true; id: string; text: string }> {
    return this.request('POST', '/api/transcribe', {
      body: { id: mediaId },
    });
  }
}
