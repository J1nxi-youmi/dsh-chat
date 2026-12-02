import type {
  AppPreferences,
  CustomStickerItem,
  MessageDTO,
  RoomItem,
  ServerProfile,
  SessionData,
} from '../types';

const GLOBAL_NS = '_global';

async function rawGet<T>(namespace: string, key: string): Promise<T | null> {
  if (window.qingyuAPI) {
    return window.qingyuAPI.storeGet<T>(namespace, key);
  }
  try {
    const item = localStorage.getItem(`qy::${namespace}::${key}`);
    return item ? (JSON.parse(item) as T) : null;
  } catch {
    return null;
  }
}

async function rawSet(namespace: string, key: string, value: unknown): Promise<void> {
  if (window.qingyuAPI) {
    await window.qingyuAPI.storeSet(namespace, key, value);
    return;
  }
  try {
    localStorage.setItem(`qy::${namespace}::${key}`, JSON.stringify(value));
  } catch {
    // ignore quota error
  }
}

async function rawDelete(namespace: string, key: string): Promise<void> {
  if (window.qingyuAPI) {
    await window.qingyuAPI.storeDelete(namespace, key);
    return;
  }
  try {
    localStorage.removeItem(`qy::${namespace}::${key}`);
  } catch {
    // ignore
  }
}

function hostNamespace(host: string): string {
  return `host_${host.toLowerCase().replace(/[^a-z0-9._-]/g, '_')}`;
}

export async function getLastServer(): Promise<ServerProfile | null> {
  return rawGet<ServerProfile>(GLOBAL_NS, 'last_server');
}

export async function saveLastServer(profile: ServerProfile): Promise<void> {
  await rawSet(GLOBAL_NS, 'last_server', profile);
  const history = (await getServerHistory()).filter((item) => item.host !== profile.host);
  history.unshift(profile);
  await rawSet(GLOBAL_NS, 'server_history', history.slice(0, 8));
}

export async function clearLastServer(): Promise<void> {
  await rawDelete(GLOBAL_NS, 'last_server');
}

export async function getServerHistory(): Promise<ServerProfile[]> {
  return (await rawGet<ServerProfile[]>(GLOBAL_NS, 'server_history')) ?? [];
}

export async function getHostSession(host: string): Promise<SessionData | null> {
  return rawGet<SessionData>(hostNamespace(host), 'session');
}

export async function saveHostSession(host: string, session: SessionData): Promise<void> {
  await rawSet(hostNamespace(host), 'session', session);
}

export async function clearHostSession(host: string): Promise<void> {
  await rawDelete(hostNamespace(host), 'session');
}

export async function getCachedRooms(host: string): Promise<RoomItem[]> {
  return (await rawGet<RoomItem[]>(hostNamespace(host), 'rooms')) ?? [];
}

export async function saveCachedRooms(host: string, rooms: RoomItem[]): Promise<void> {
  await rawSet(hostNamespace(host), 'rooms', rooms);
}

export async function getCachedMessages(host: string, roomId: string): Promise<MessageDTO[]> {
  return (await rawGet<MessageDTO[]>(hostNamespace(host), `msgs_${roomId}`)) ?? [];
}

export async function saveCachedMessages(
  host: string,
  roomId: string,
  messages: MessageDTO[],
): Promise<void> {
  // 每个房间本地保留最近 1000 条消息，保证 0ms 首屏秒开与低磁盘占用
  const trimmed = messages.length > 1000 ? messages.slice(-1000) : messages;
  await rawSet(hostNamespace(host), `msgs_${roomId}`, trimmed);
}

// ---- 外观与桌面偏好 ----

const DEFAULT_PREFS: AppPreferences = {
  theme: 'system',
  minimizeToTray: true,
};

export async function getAppPreferences(): Promise<AppPreferences> {
  const saved = await rawGet<Partial<AppPreferences>>(GLOBAL_NS, 'app_prefs');
  return {
    theme: saved?.theme === 'light' || saved?.theme === 'dark' ? saved.theme : 'system',
    minimizeToTray: typeof saved?.minimizeToTray === 'boolean' ? saved.minimizeToTray : true,
  };
}

export async function saveAppPreferences(prefs: AppPreferences): Promise<void> {
  await rawSet(GLOBAL_NS, 'app_prefs', { ...DEFAULT_PREFS, ...prefs });
}

// ---- 自定义表情包（按 host 隔离） ----

export async function getCustomStickers(host: string): Promise<CustomStickerItem[]> {
  return (await rawGet<CustomStickerItem[]>(hostNamespace(host), 'custom_stickers')) ?? [];
}

export async function saveCustomStickers(
  host: string,
  stickers: CustomStickerItem[],
): Promise<void> {
  await rawSet(hostNamespace(host), 'custom_stickers', stickers);
}

// ---- 仅本地隐藏删除的消息 ID（按 host 隔离） ----

export async function getHiddenMessageIds(host: string): Promise<string[]> {
  return (await rawGet<string[]>(hostNamespace(host), 'hidden_msgs')) ?? [];
}

export async function saveHiddenMessageIds(host: string, ids: string[]): Promise<void> {
  const trimmed = ids.length > 2000 ? ids.slice(-2000) : ids;
  await rawSet(hostNamespace(host), 'hidden_msgs', trimmed);
}

// ---- 语音转文字结果缓存（按 host 隔离） ----

export async function getTranscriptCache(host: string): Promise<Record<string, string>> {
  return (await rawGet<Record<string, string>>(hostNamespace(host), 'voice_transcripts')) ?? {};
}

export async function saveTranscriptCache(
  host: string,
  cache: Record<string, string>,
): Promise<void> {
  await rawSet(hostNamespace(host), 'voice_transcripts', cache);
}

// ---- 本地隐藏（移除）的会话 ID（按 host 隔离） ----

export async function getHiddenRoomIds(host: string): Promise<string[]> {
  return (await rawGet<string[]>(hostNamespace(host), 'hidden_rooms')) ?? [];
}

export async function saveHiddenRoomIds(host: string, ids: string[]): Promise<void> {
  await rawSet(hostNamespace(host), 'hidden_rooms', ids);
}

export async function clearCachedMessages(host: string, roomId: string): Promise<void> {
  await rawDelete(hostNamespace(host), `msgs_${roomId}`);
}
