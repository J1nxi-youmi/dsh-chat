import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useVirtualizer } from '@tanstack/react-virtual';
import {
  Copy,
  FileText,
  Image as ImageIcon,
  MessageSquare,
  Mic,
  Paperclip,
  RefreshCw,
  Reply,
  RotateCcw,
  Search,
  Send,
  Settings,
  Smile,
  Square,
  Trash2,
  Upload,
  Users,
  X,
} from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import {
  clearCachedMessages,
  getCachedMessages,
  getCachedRooms,
  getCustomStickers,
  getHiddenMessageIds,
  getHiddenRoomIds,
  getTranscriptCache,
  saveCachedMessages,
  saveCachedRooms,
  saveCustomStickers,
  saveHiddenMessageIds,
  saveHiddenRoomIds,
  saveTranscriptCache,
} from '../services/storage';
import { QingyuWsClient } from '../services/ws';
import type {
  AppPreferences,
  CustomStickerItem,
  MessageAttachment,
  MessageDTO,
  RoomItem,
  ServerProfile,
  SessionData,
  UserProfile,
  WsConnectionState,
  WsIncomingEvent,
} from '../types';
import { Avatar } from './Avatar';
import { ContactsView } from './ContactsView';
import { GroupMembersModal } from './GroupMembersModal';
import { ImageLightbox } from './ImageLightbox';
import { SettingsModal } from './SettingsModal';
import { StickerPanel } from './StickerPanel';
import { UserProfileModal } from './UserProfileModal';
import { VoiceBubble } from './VoiceBubble';

interface ChatLayoutProps {
  server: ServerProfile;
  session: SessionData;
  appVersion: string;
  prefs: AppPreferences;
  onPrefsChange: (prefs: AppPreferences) => void;
  onUserUpdated: (user: UserProfile) => void;
  onLogout: (reason?: string) => void;
  onSwitchServer: () => void;
  onNotify: (text: string) => void;
}

interface PendingAttachment {
  localId: string;
  file: File;
  kind: 'image' | 'file';
  previewUrl?: string;
}

interface ContextMenuState {
  x: number;
  y: number;
  msg: MessageDTO;
}

interface RoomContextMenuState {
  x: number;
  y: number;
  room: RoomItem;
}

function generateClientMsgId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `win_${Date.now()}_${Math.random().toString(36).slice(2, 10)}`;
}

function mergeMessages(existing: MessageDTO[], incoming: MessageDTO[]): MessageDTO[] {
  const byKey = new Map<string, MessageDTO>();
  for (const m of existing) {
    const key = m.seq > 0 ? `seq:${m.seq}` : `cid:${m.client_msg_id}`;
    byKey.set(key, m);
  }
  for (const m of incoming) {
    if (m.seq > 0 && m.client_msg_id) {
      byKey.delete(`cid:${m.client_msg_id}`);
    }
    const key = m.seq > 0 ? `seq:${m.seq}` : `cid:${m.client_msg_id}`;
    byKey.set(key, { ...m, pending: false, failed: false });
  }
  return Array.from(byKey.values()).sort((a, b) => {
    if (a.seq > 0 && b.seq > 0) return a.seq - b.seq;
    if (a.seq > 0) return -1;
    if (b.seq > 0) return 1;
    return a.created_at - b.created_at;
  });
}

function formatShortTime(ts: number): string {
  if (!ts) return '';
  const d = new Date(ts);
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) {
    return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  }
  return `${d.getMonth() + 1}/${d.getDate()}`;
}

function renderMessageText(text: string): React.ReactNode {
  const urlRegex = /(https?:\/\/[^\s<>"']+)/g;
  const parts = text.split(urlRegex);
  return parts.map((part, idx) => {
    if (/^https?:\/\//i.test(part)) {
      return (
        <a
          key={idx}
          href={part}
          className="msg-link"
          onClick={(e) => {
            e.preventDefault();
            if (window.qingyuAPI) {
              void window.qingyuAPI.openExternal(part);
            } else {
              window.open(part, '_blank', 'noopener,noreferrer');
            }
          }}
        >
          {part}
        </a>
      );
    }
    return <React.Fragment key={idx}>{part}</React.Fragment>;
  });
}

export const ChatLayout: React.FC<ChatLayoutProps> = ({
  server,
  session,
  appVersion,
  prefs,
  onPrefsChange,
  onUserUpdated,
  onLogout,
  onSwitchServer,
  onNotify,
}) => {
  const api = useMemo(
    () => new QingyuApiClient(server.apiBase, session.token),
    [server.apiBase, session.token],
  );

  const [navTab, setNavTab] = useState<'messages' | 'contacts'>('messages');
  const [rooms, setRooms] = useState<RoomItem[]>([]);
  const [activeRoomId, setActiveRoomId] = useState<string | null>(null);
  const [messagesByRoom, setMessagesByRoom] = useState<Record<string, MessageDTO[]>>({});
  const [wsState, setWsState] = useState<WsConnectionState>('disconnected');

  const [roomSearch, setRoomSearch] = useState('');
  const [msgSearch, setMsgSearch] = useState('');
  const [showMsgSearch, setShowMsgSearch] = useState(false);
  const [highlightMsgId, setHighlightMsgId] = useState<string | null>(null);

  const [draft, setDraft] = useState('');
  const [replyTo, setReplyTo] = useState<MessageDTO | null>(null);
  const [pendingFiles, setPendingFiles] = useState<PendingAttachment[]>([]);
  const [uploading, setUploading] = useState(false);
  const [dragActive, setDragActive] = useState(false);

  // 表情包、灯箱、右键菜单、设置
  const [showStickerPanel, setShowStickerPanel] = useState(false);
  const [stickers, setStickers] = useState<CustomStickerItem[]>([]);
  const [hiddenMsgIds, setHiddenMsgIds] = useState<Set<string>>(new Set());
  const [hiddenRoomIds, setHiddenRoomIds] = useState<Set<string>>(new Set());
  const [transcripts, setTranscripts] = useState<Record<string, string>>({});
  const [transcribingIds, setTranscribingIds] = useState<Set<string>>(new Set());
  const [lightbox, setLightbox] = useState<{ src: string; filename?: string } | null>(null);
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null);
  const [roomContextMenu, setRoomContextMenu] = useState<RoomContextMenuState | null>(null);
  const [showSettings, setShowSettings] = useState(false);
  const [showGroupMembers, setShowGroupMembers] = useState(false);
  const [profileModal, setProfileModal] = useState<{
    uid: number;
    name?: string;
    avatar?: string;
  } | null>(null);
  const [pendingFriendCount, setPendingFriendCount] = useState(0);

  // 语音录制状态
  const [recording, setRecording] = useState(false);
  const [recordSeconds, setRecordSeconds] = useState(0);
  const mediaRecorderRef = useRef<MediaRecorder | null>(null);
  const recordChunksRef = useRef<Blob[]>([]);
  const recordTimerRef = useRef<number | null>(null);
  const recordStartMsRef = useRef<number>(0);
  const recordCancelRef = useRef<boolean>(false);

  const activeRoomIdRef = useRef<string | null>(null);
  const messagesRef = useRef<Record<string, MessageDTO[]>>({});
  const roomsRef = useRef<RoomItem[]>([]);
  const wsClientRef = useRef<QingyuWsClient | null>(null);

  const viewportRef = useRef<HTMLDivElement>(null);
  const roomSearchInputRef = useRef<HTMLInputElement>(null);
  const imageInputRef = useRef<HTMLInputElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  activeRoomIdRef.current = activeRoomId;
  messagesRef.current = messagesByRoom;
  roomsRef.current = rooms;

  const totalUnread = useMemo(
    () =>
      rooms
        .filter((r) => !hiddenRoomIds.has(r.id))
        .reduce((sum, r) => sum + (r.unread_count || 0), 0),
    [rooms, hiddenRoomIds],
  );

  // Ctrl+K 全局快捷搜索 + 点击空白关闭右键菜单/表情面板
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setNavTab('messages');
        window.setTimeout(() => {
          roomSearchInputRef.current?.focus();
          roomSearchInputRef.current?.select();
        }, 0);
      } else if (e.key === 'Escape') {
        setContextMenu(null);
        setRoomContextMenu(null);
        setShowStickerPanel(false);
      }
    };
    const onGlobalClick = () => {
      setContextMenu(null);
      setRoomContextMenu(null);
    };
    window.addEventListener('keydown', onKeyDown);
    window.addEventListener('click', onGlobalClick);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
      window.removeEventListener('click', onGlobalClick);
    };
  }, []);

  const updateRoomMessages = useCallback(
    (roomId: string, updater: (prev: MessageDTO[]) => MessageDTO[]) => {
      setMessagesByRoom((prev) => {
        const current = prev[roomId] ?? [];
        const nextList = updater(current);
        void saveCachedMessages(server.host, roomId, nextList);
        return { ...prev, [roomId]: nextList };
      });
    },
    [server.host],
  );

  const refreshRooms = useCallback(async () => {
    try {
      const res = await api.getRooms();
      const sorted = [...(res.items ?? [])].sort((a, b) => (b.updated_at || 0) - (a.updated_at || 0));
      setRooms(sorted);
      void saveCachedRooms(server.host, sorted);
      if (!activeRoomIdRef.current && sorted.length > 0) {
        setActiveRoomId(sorted[0].id);
      }
    } catch (err) {
      if (err instanceof ApiError && err.status === 401) {
        onLogout('登录凭证已失效，请重新登录');
      }
    }
  }, [api, server.host, onLogout]);

  const markRoomRead = useCallback(
    async (roomId: string, readSeq: number) => {
      if (readSeq <= 0) return;
      setRooms((prev) =>
        prev.map((r) =>
          r.id === roomId
            ? {
                ...r,
                read_seq: Math.max(r.read_seq, readSeq),
                unread_count: Math.max(0, r.last_seq - Math.max(r.read_seq, readSeq)),
              }
            : r,
        ),
      );
      try {
        await api.markRead(roomId, readSeq);
      } catch {
        // ignore
      }
    },
    [api],
  );

  const syncRoomIncremental = useCallback(
    async (roomId: string) => {
      let localList = messagesRef.current[roomId];
      if (!localList) {
        localList = await getCachedMessages(server.host, roomId);
        if (localList.length > 0) {
          setMessagesByRoom((prev) => (prev[roomId] ? prev : { ...prev, [roomId]: localList! }));
        }
      }

      let cursor = localList.reduce((max, m) => (m.seq > max ? m.seq : max), 0);
      let hasMore = true;

      try {
        while (hasMore) {
          const res = await api.fetchMessages(roomId, cursor, 100);
          const batch = res.items ?? [];
          if (batch.length > 0) {
            cursor = batch[batch.length - 1].seq;
            updateRoomMessages(roomId, (prev) => mergeMessages(prev, batch));
          }
          hasMore = Boolean(res.has_more) && batch.length > 0;
        }
        if (activeRoomIdRef.current === roomId && cursor > 0) {
          void markRoomRead(roomId, cursor);
        }
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          onLogout('登录凭证已失效，请重新登录');
        }
      }
    },
    [api, server.host, updateRoomMessages, markRoomRead, onLogout],
  );

  // 初始化：本地缓存（会话、自定义表情、隐藏消息、语音转写缓存）+ 服务端同步
  useEffect(() => {
    let cancelled = false;
    const bootstrap = async () => {
      const [cachedRooms, savedStickers, savedHidden, savedHiddenRooms, savedTranscripts] =
        await Promise.all([
          getCachedRooms(server.host),
          getCustomStickers(server.host),
          getHiddenMessageIds(server.host),
          getHiddenRoomIds(server.host),
          getTranscriptCache(server.host),
        ]);
      if (cancelled) return;

      setStickers(savedStickers);
      setHiddenMsgIds(new Set(savedHidden));
      setHiddenRoomIds(new Set(savedHiddenRooms));
      setTranscripts(savedTranscripts);

      if (cachedRooms.length > 0) {
        setRooms(cachedRooms);
        const hiddenSet = new Set(savedHiddenRooms);
        const firstVisible = cachedRooms.find((r) => !hiddenSet.has(r.id));
        if (firstVisible) {
          setActiveRoomId((prev) => prev ?? firstVisible.id);
        }
      }

      try {
        const me = await api.getMe();
        if (!cancelled) onUserUpdated(me);
      } catch (err) {
        if (!cancelled && err instanceof ApiError && err.status === 401) {
          onLogout('登录凭证已失效，请重新登录');
          return;
        }
      }

      if (!cancelled) {
        await refreshRooms();
      }

      try {
        const friends = await api.getFriends();
        if (!cancelled) {
          setPendingFriendCount(friends.incoming_requests?.length ?? 0);
        }
      } catch {
        // ignore
      }
    };
    void bootstrap();
    return () => {
      cancelled = true;
    };
  }, [api, server.host, refreshRooms, onUserUpdated, onLogout]);

  useEffect(() => {
    if (!activeRoomId) return;
    setReplyTo(null);
    setShowStickerPanel(false);
    void syncRoomIncremental(activeRoomId);
  }, [activeRoomId, syncRoomIncremental]);

  useEffect(() => {
    if (!window.qingyuAPI) return;
    return window.qingyuAPI.onNotificationClick(({ roomId }) => {
      if (roomId) {
        setNavTab('messages');
        setActiveRoomId(roomId);
      }
    });
  }, []);

  // WebSocket 实时事件
  useEffect(() => {
    const client = new QingyuWsClient(server.wsUrl, session.token, {
      onStateChange: (state) => {
        setWsState(state);
        if (state === 'connected') {
          void api
            .getMe()
            .then((me) => onUserUpdated(me))
            .catch(() => undefined);
          void refreshRooms();
          if (activeRoomIdRef.current) {
            void syncRoomIncremental(activeRoomIdRef.current);
          }
        }
      },
      onAuthError: (msg) => onLogout(msg),
      onEvent: (event: WsIncomingEvent) => {
        if (event.type === 'msg.new') {
          const msg = event.message;
          const roomId = event.room_id || msg.room_id;
          // 收到该会话的新消息时自动取消隐藏
          setHiddenRoomIds((prev) => {
            if (!prev.has(roomId)) return prev;
            const next = new Set(prev);
            next.delete(roomId);
            void saveHiddenRoomIds(server.host, Array.from(next));
            return next;
          });
          const existing = messagesRef.current[roomId] ?? [];
          const localMax = existing.reduce((max, item) => (item.seq > max ? item.seq : max), 0);

          if (localMax === 0 || msg.seq === localMax + 1 || msg.seq <= localMax) {
            updateRoomMessages(roomId, (prev) => mergeMessages(prev, [msg]));
          } else {
            void syncRoomIncremental(roomId);
          }

          const isCurrentRoom = activeRoomIdRef.current === roomId;
          setRooms((prev) => {
            const exists = prev.some((r) => r.id === roomId);
            if (!exists) {
              void refreshRooms();
              return prev;
            }
            const next = prev.map((r) => {
              if (r.id !== roomId) return r;
              const nextLastSeq = Math.max(r.last_seq, msg.seq);
              const nextReadSeq =
                isCurrentRoom || msg.sender_uid === session.uid
                  ? Math.max(r.read_seq, nextLastSeq)
                  : r.read_seq;
              return {
                ...r,
                last_seq: nextLastSeq,
                read_seq: nextReadSeq,
                unread_count: Math.max(0, nextLastSeq - nextReadSeq),
                last_message: msg,
                updated_at: msg.created_at || Date.now(),
              };
            });
            next.sort((a, b) => (b.updated_at || 0) - (a.updated_at || 0));
            void saveCachedRooms(server.host, next);
            return next;
          });

          if (isCurrentRoom && msg.seq > 0) {
            void markRoomRead(roomId, msg.seq);
          }

          if (msg.sender_uid !== session.uid && window.qingyuAPI) {
            void window.qingyuAPI.isFocused().then((focused) => {
              if (!focused) {
                const room = roomsRef.current.find((r) => r.id === roomId);
                const title = room?.title || msg.sender_nickname || '青屿新消息';
                const attKind = msg.attachments?.[0]?.kind;
                const preview = msg.revoked
                  ? '撤回了一条消息'
                  : msg.text || (attKind === 'voice' ? '[语音]' : attKind === 'image' ? '[图片]' : '[附件]');
                void window.qingyuAPI?.notify({
                  title,
                  body: `${msg.sender_nickname}: ${preview}`,
                  roomId,
                });
              }
            });
          }
        } else if (event.type === 'msg.revoke') {
          updateRoomMessages(event.room_id, (prev) =>
            prev.map((m) =>
              m.id === event.id || m.seq === event.seq
                ? { ...m, revoked: true, deleted_at: event.deleted_at, text: '' }
                : m,
            ),
          );
          setRooms((prev) =>
            prev.map((r) =>
              r.id === event.room_id &&
              r.last_message &&
              typeof r.last_message !== 'string' &&
              r.last_message.id === event.id
                ? { ...r, last_message: { ...r.last_message, revoked: true, text: '' } }
                : r,
            ),
          );
        } else if (event.type === 'read.sync') {
          if (event.uid === session.uid) {
            setRooms((prev) =>
              prev.map((r) =>
                r.id === event.room_id
                  ? {
                      ...r,
                      read_seq: Math.max(r.read_seq, event.read_seq),
                      unread_count: Math.max(0, r.last_seq - Math.max(r.read_seq, event.read_seq)),
                    }
                  : r,
              ),
            );
          }
        } else if (event.type === 'profile.sync' && event.user) {
          const updated = event.user;
          if (updated.uid === session.uid) {
            onUserUpdated(updated);
          }
          // 同步刷新会话列表与当前已加载消息里的头像与昵称
          setMessagesByRoom((prev) => {
            const next: Record<string, MessageDTO[]> = {};
            for (const [rid, list] of Object.entries(prev)) {
              let changed = false;
              const mapped = list.map((m) => {
                if (m.sender_uid !== updated.uid) return m;
                changed = true;
                return {
                  ...m,
                  sender_nickname: updated.nickname || m.sender_nickname,
                  sender_avatar_url: updated.avatar_url,
                };
              });
              next[rid] = changed ? mapped : list;
              if (changed) void saveCachedMessages(server.host, rid, mapped);
            }
            return next;
          });
          void refreshRooms();
        }
      },
    });

    wsClientRef.current = client;
    client.connect();

    return () => {
      client.disconnect();
      wsClientRef.current = null;
    };
  }, [
    server.wsUrl,
    server.host,
    session.token,
    session.uid,
    refreshRooms,
    syncRoomIncremental,
    updateRoomMessages,
    markRoomRead,
    onLogout,
  ]);

  const activeRoom = useMemo(
    () => rooms.find((r) => r.id === activeRoomId) ?? null,
    [rooms, activeRoomId],
  );

  const filteredRooms = useMemo(() => {
    const visible = rooms.filter((r) => !hiddenRoomIds.has(r.id));
    const q = roomSearch.trim().toLowerCase();
    if (!q) return visible;
    return visible.filter(
      (r) => r.title.toLowerCase().includes(q) || r.id.toLowerCase().includes(q),
    );
  }, [rooms, hiddenRoomIds, roomSearch]);

  const allVisibleRoomMessages = useMemo(() => {
    const raw = activeRoomId ? (messagesByRoom[activeRoomId] ?? []) : [];
    return raw.filter((m) => !hiddenMsgIds.has(m.id));
  }, [activeRoomId, messagesByRoom, hiddenMsgIds]);

  const activeMessages = useMemo(() => {
    const q = msgSearch.trim().toLowerCase();
    if (!q) return allVisibleRoomMessages;
    return allVisibleRoomMessages.filter(
      (m) =>
        !m.revoked &&
        (m.text.toLowerCase().includes(q) || m.sender_nickname.toLowerCase().includes(q)),
    );
  }, [allVisibleRoomMessages, msgSearch]);

  const messageMap = useMemo(() => {
    const map = new Map<string, MessageDTO>();
    for (const m of allVisibleRoomMessages) {
      map.set(m.id, m);
    }
    return map;
  }, [allVisibleRoomMessages]);

  const rowVirtualizer = useVirtualizer({
    count: activeMessages.length,
    getScrollElement: () => viewportRef.current,
    estimateSize: () => 88,
    overscan: 10,
  });

  const lastMessageKey =
    activeMessages.length > 0
      ? `${activeRoomId}:${activeMessages[activeMessages.length - 1].id}:${activeMessages.length}`
      : '';
  useEffect(() => {
    if (!activeRoomId || activeMessages.length === 0 || msgSearch.trim() || highlightMsgId) return;
    rowVirtualizer.scrollToIndex(activeMessages.length - 1, { align: 'end' });
  }, [lastMessageKey, activeRoomId, msgSearch, highlightMsgId]);

  const enqueueFiles = (files: FileList | File[], forceKind?: 'image' | 'file') => {
    const list = Array.from(files);
    if (list.length === 0) return;
    const added: PendingAttachment[] = [];
    for (const file of list) {
      const kind: 'image' | 'file' =
        forceKind ?? (file.type.startsWith('image/') ? 'image' : 'file');
      const maxBytes = kind === 'image' ? 10 * 1024 * 1024 : 20 * 1024 * 1024;
      if (file.size > maxBytes) {
        onNotify(`${file.name} 超过大小限制（${kind === 'image' ? '10MB' : '20MB'}）`);
        continue;
      }
      added.push({
        localId: generateClientMsgId(),
        file,
        kind,
        previewUrl: kind === 'image' ? URL.createObjectURL(file) : undefined,
      });
    }
    if (added.length > 0) {
      setPendingFiles((prev) => [...prev, ...added].slice(0, 9));
    }
  };

  const removePendingFile = (localId: string) => {
    setPendingFiles((prev) => {
      const target = prev.find((item) => item.localId === localId);
      if (target?.previewUrl) URL.revokeObjectURL(target.previewUrl);
      return prev.filter((item) => item.localId !== localId);
    });
  };

  const sendPayload = useCallback(
    async (text: string, attachments: MessageAttachment[] = []) => {
      if (!activeRoomId) return;
      const trimmed = text.trim();
      if (!trimmed && attachments.length === 0) return;

      const clientMsgId = generateClientMsgId();
      const replyId = replyTo?.id ?? null;

      const optimistic: MessageDTO = {
        id: `local_${clientMsgId}`,
        room_id: activeRoomId,
        seq: 0,
        sender_uid: session.uid,
        sender_nickname: session.user.nickname,
        sender_avatar_url: session.user.avatar_url,
        client_msg_id: clientMsgId,
        reply_to_id: replyId,
        text: trimmed,
        attachments,
        created_at: Date.now(),
        edited_at: null,
        deleted_at: null,
        revoked: false,
        pending: true,
      };

      updateRoomMessages(activeRoomId, (prev) => mergeMessages(prev, [optimistic]));
      setDraft('');
      setReplyTo(null);

      try {
        const res = await api.sendMessage(activeRoomId, {
          client_msg_id: clientMsgId,
          text: trimmed,
          reply_to_id: replyId,
          attachments,
        });
        if (res.message) {
          updateRoomMessages(activeRoomId, (prev) => mergeMessages(prev, [res.message]));
          setRooms((prev) => {
            const next = prev.map((r) =>
              r.id === activeRoomId
                ? {
                    ...r,
                    last_seq: Math.max(r.last_seq, res.seq),
                    read_seq: Math.max(r.read_seq, res.seq),
                    unread_count: 0,
                    last_message: res.message,
                    updated_at: res.message.created_at || Date.now(),
                  }
                : r,
            );
            next.sort((a, b) => (b.updated_at || 0) - (a.updated_at || 0));
            return next;
          });
        }
      } catch (err) {
        updateRoomMessages(activeRoomId, (prev) =>
          prev.map((m) =>
            m.client_msg_id === clientMsgId ? { ...m, pending: false, failed: true } : m,
          ),
        );
        onNotify(err instanceof ApiError ? err.message : '消息发送失败');
      }
    },
    [activeRoomId, api, replyTo, session.uid, session.user, updateRoomMessages, onNotify],
  );

  const handleSendComposite = async () => {
    if (!activeRoomId || uploading) return;
    if (!draft.trim() && pendingFiles.length === 0) return;

    const attachments: MessageAttachment[] = [];
    if (pendingFiles.length > 0) {
      setUploading(true);
      try {
        for (const item of pendingFiles) {
          const uploaded = await api.uploadMedia(item.file, item.kind);
          attachments.push({
            id: uploaded.id,
            kind: uploaded.kind,
            name: uploaded.name,
            mime: uploaded.mime,
            size: uploaded.size,
          });
        }
        for (const item of pendingFiles) {
          if (item.previewUrl) URL.revokeObjectURL(item.previewUrl);
        }
        setPendingFiles([]);
      } catch (err) {
        onNotify(err instanceof ApiError ? err.message : '附件上传失败');
        setUploading(false);
        return;
      } finally {
        setUploading(false);
      }
    }

    await sendPayload(draft, attachments);
  };

  // ---- 语音录制 ----
  const startVoiceRecording = async () => {
    if (recording || !activeRoomId) return;
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const mimeType = MediaRecorder.isTypeSupported('audio/webm;codecs=opus')
        ? 'audio/webm;codecs=opus'
        : 'audio/webm';
      const recorder = new MediaRecorder(stream, { mimeType });
      recordChunksRef.current = [];
      recordCancelRef.current = false;
      recordStartMsRef.current = Date.now();

      recorder.ondataavailable = (ev) => {
        if (ev.data && ev.data.size > 0) {
          recordChunksRef.current.push(ev.data);
        }
      };

      recorder.onstop = async () => {
        stream.getTracks().forEach((t) => t.stop());
        if (recordTimerRef.current !== null) {
          window.clearInterval(recordTimerRef.current);
          recordTimerRef.current = null;
        }
        setRecording(false);
        setRecordSeconds(0);

        if (recordCancelRef.current) return;
        const durationSec = Math.max(1, Number(((Date.now() - recordStartMsRef.current) / 1000).toFixed(1)));
        const blob = new Blob(recordChunksRef.current, { type: mimeType });
        if (blob.size < 200) {
          onNotify('录音时间太短');
          return;
        }

        const voiceFile = new File([blob], `voice_${Date.now()}.webm`, { type: mimeType });
        setUploading(true);
        try {
          const uploaded = await api.uploadMedia(voiceFile, 'voice', durationSec);
          await sendPayload('', [
            {
              id: uploaded.id,
              kind: 'voice',
              name: uploaded.name,
              mime: uploaded.mime,
              size: uploaded.size,
              duration: durationSec,
            },
          ]);
        } catch (err) {
          onNotify(err instanceof ApiError ? err.message : '语音发送失败');
        } finally {
          setUploading(false);
        }
      };

      mediaRecorderRef.current = recorder;
      recorder.start();
      setRecording(true);
      setRecordSeconds(0);
      recordTimerRef.current = window.setInterval(() => {
        setRecordSeconds((s) => s + 1);
      }, 1000);
    } catch {
      onNotify('无法访问麦克风，请检查系统录音权限');
    }
  };

  const stopVoiceRecording = (cancel: boolean) => {
    recordCancelRef.current = cancel;
    if (mediaRecorderRef.current && mediaRecorderRef.current.state !== 'inactive') {
      mediaRecorderRef.current.stop();
    }
  };

  // ---- 语音转文字 ----
  const handleTranscribe = async (mediaId: string) => {
    if (transcribingIds.has(mediaId)) return;
    setTranscribingIds((prev) => new Set(prev).add(mediaId));
    try {
      const res = await api.transcribeMedia(mediaId);
      setTranscripts((prev) => {
        const next = { ...prev, [mediaId]: res.text };
        void saveTranscriptCache(server.host, next);
        return next;
      });
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '语音转文字失败');
    } finally {
      setTranscribingIds((prev) => {
        const next = new Set(prev);
        next.delete(mediaId);
        return next;
      });
    }
  };

  // ---- 自定义表情包 ----
  const handleAddSticker = async (file: File, label: string) => {
    if (file.size > 5 * 1024 * 1024) {
      onNotify('表情图片不能超过 5MB');
      return;
    }
    try {
      const uploaded = await api.uploadMedia(file, 'image');
      const item: CustomStickerItem = {
        id: generateClientMsgId(),
        mediaId: uploaded.id,
        name: label,
        tags: [label],
        createdAt: Date.now(),
      };
      setStickers((prev) => {
        const next = [item, ...prev];
        void saveCustomStickers(server.host, next);
        return next;
      });
      onNotify('已添加到我的表情');
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '添加表情失败');
    }
  };

  const handleSendSticker = async (sticker: CustomStickerItem) => {
    setShowStickerPanel(false);
    setStickers((prev) => {
      const next = prev.map((s) => (s.id === sticker.id ? { ...s, lastUsedAt: Date.now() } : s));
      void saveCustomStickers(server.host, next);
      return next;
    });
    await sendPayload('', [{ id: sticker.mediaId, kind: 'image', name: `${sticker.name}.png` }]);
  };

  const handleDeleteSticker = (id: string) => {
    setStickers((prev) => {
      const next = prev.filter((s) => s.id !== id);
      void saveCustomStickers(server.host, next);
      return next;
    });
  };

  // ---- 撤回与本地隐藏删除 ----
  const handleRevoke = async (msg: MessageDTO) => {
    if (!activeRoomId || !msg.id) return;
    try {
      await api.revokeMessage(activeRoomId, msg.id);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '撤回失败');
    }
  };

  const handleLocalHideMessage = (msgId: string) => {
    setHiddenMsgIds((prev) => {
      const next = new Set(prev);
      next.add(msgId);
      void saveHiddenMessageIds(server.host, Array.from(next));
      return next;
    });
    onNotify('已在本地隐藏该消息');
  };

  const handleLocateMessage = (msgId: string) => {
    setMsgSearch('');
    setShowMsgSearch(false);
    setHighlightMsgId(msgId);
    window.setTimeout(() => {
      const idx = allVisibleRoomMessages.findIndex((m) => m.id === msgId);
      if (idx >= 0) {
        rowVirtualizer.scrollToIndex(idx, { align: 'center' });
      }
    }, 30);
    window.setTimeout(() => {
      setHighlightMsgId((curr) => (curr === msgId ? null : curr));
    }, 2200);
  };

  const handleOpenRoomFromContacts = async (roomId: string) => {
    setHiddenRoomIds((prev) => {
      if (!prev.has(roomId)) return prev;
      const next = new Set(prev);
      next.delete(roomId);
      void saveHiddenRoomIds(server.host, Array.from(next));
      return next;
    });
    setNavTab('messages');
    await refreshRooms();
    setActiveRoomId(roomId);
  };

  const handleRemoveRoomLocally = (room: RoomItem) => {
    setHiddenRoomIds((prev) => {
      const next = new Set(prev);
      next.add(room.id);
      void saveHiddenRoomIds(server.host, Array.from(next));
      return next;
    });
    void clearCachedMessages(server.host, room.id);
    setMessagesByRoom((prev) => {
      if (!(room.id in prev)) return prev;
      const next = { ...prev };
      delete next[room.id];
      return next;
    });
    if (activeRoomId === room.id) {
      const nextVisible = rooms.find((r) => r.id !== room.id && !hiddenRoomIds.has(r.id));
      setActiveRoomId(nextVisible?.id ?? null);
    }
    onNotify(`已删除会话「${room.title || room.id}」（有新消息时会自动恢复）`);
  };

  return (
    <div className="chat-shell">
      {/* 最左侧 66px 纵向导航栏 */}
      <nav className="nav-rail" aria-label="主导航">
        <div className="nav-rail-top">
          <button
            type="button"
            className="rail-avatar-btn"
            title={`${session.user.nickname} (#${session.uid})`}
            onClick={() => setShowSettings(true)}
          >
            <Avatar
              name={session.user.nickname}
              src={api.resolveUrl(session.user.avatar_url)}
              size={40}
            />
            <span className={`rail-status-dot ${wsState}`} />
          </button>

          <button
            type="button"
            className={`nav-rail-btn ${navTab === 'messages' ? 'active' : ''}`}
            onClick={() => setNavTab('messages')}
          >
            <MessageSquare size={20} />
            <span>消息</span>
            {totalUnread > 0 && (
              <span className="rail-badge">{totalUnread > 99 ? '99+' : totalUnread}</span>
            )}
          </button>

          <button
            type="button"
            className={`nav-rail-btn ${navTab === 'contacts' ? 'active' : ''}`}
            onClick={() => setNavTab('contacts')}
          >
            <Users size={20} />
            <span>联系人</span>
            {pendingFriendCount > 0 && <span className="rail-badge">{pendingFriendCount}</span>}
          </button>
        </div>

        <button
          type="button"
          className="nav-rail-btn"
          title="账号与设置"
          onClick={() => setShowSettings(true)}
        >
          <Settings size={20} />
          <span>设置</span>
        </button>
      </nav>

      {navTab === 'contacts' ? (
        <ContactsView
          api={api}
          myUid={session.uid}
          onOpenRoom={(roomId) => void handleOpenRoomFromContacts(roomId)}
          onNotify={onNotify}
          onPendingCountChange={setPendingFriendCount}
        />
      ) : (
        <>
          {/* 中间栏：会话列表 */}
          <aside className="sidebar" style={{ width: 276 }}>
            <div className="sidebar-top">
              <div style={{ fontWeight: 700, fontSize: 15 }}>消息</div>
              <button
                type="button"
                className="icon-btn"
                title="刷新会话"
                onClick={() => void refreshRooms()}
              >
                <RefreshCw size={16} />
              </button>
            </div>

            <div className="sidebar-search">
              <input
                ref={roomSearchInputRef}
                className="input"
                placeholder="搜索会话 (Ctrl+K)"
                value={roomSearch}
                onChange={(e) => setRoomSearch(e.target.value)}
              />
            </div>

            <div className="room-list">
              {filteredRooms.length === 0 ? (
                <div className="field-hint" style={{ textAlign: 'center', padding: 20 }}>
                  暂无会话，可在左侧「联系人」中搜索 UID 发起聊天。
                </div>
              ) : (
                filteredRooms.map((room) => {
                  const last = room.last_message;
                  const preview = !last
                    ? '暂无消息'
                    : typeof last === 'string'
                      ? last
                      : last.revoked
                        ? '已撤回一条消息'
                        : last.text ||
                          (last.attachments?.[0]?.kind === 'voice'
                            ? '[语音]'
                            : last.attachments?.[0]?.kind === 'image'
                              ? '[图片]'
                              : '[附件]');
                  return (
                    <button
                      key={room.id}
                      type="button"
                      className={`room-item ${room.id === activeRoomId ? 'active' : ''}`}
                      onClick={() => setActiveRoomId(room.id)}
                      onContextMenu={(e) => {
                        e.preventDefault();
                        setContextMenu(null);
                        setRoomContextMenu({ x: e.clientX, y: e.clientY, room });
                      }}
                    >
                      <Avatar name={room.title} src={api.resolveUrl(room.avatar_url)} size={40} />
                      <div className="room-body">
                        <div className="room-head">
                          <span className="room-title">{room.title || room.id}</span>
                          <span className="room-time">{formatShortTime(room.updated_at)}</span>
                        </div>
                        <div className="room-preview-row">
                          <span className="room-preview">{preview}</span>
                          {room.unread_count > 0 && (
                            <span className="unread-pill">
                              {room.unread_count > 99 ? '99+' : room.unread_count}
                            </span>
                          )}
                        </div>
                      </div>
                    </button>
                  );
                })
              )}
            </div>
          </aside>

          {/* 右侧聊天主区域（支持拖拽上传） */}
          <main
            className="chat-main"
            style={{ position: 'relative' }}
            onDragOver={(e) => {
              if (!activeRoom) return;
              e.preventDefault();
              if (!dragActive) setDragActive(true);
            }}
            onDragLeave={(e) => {
              if (e.currentTarget === e.target) setDragActive(false);
            }}
            onDrop={(e) => {
              e.preventDefault();
              setDragActive(false);
              if (!activeRoom) return;
              if (e.dataTransfer.files?.length) {
                enqueueFiles(e.dataTransfer.files);
              }
            }}
          >
            {dragActive && (
              <div className="drop-overlay">
                <Upload size={32} />
                <span>松开鼠标即可添加到待发送附件预览栏</span>
              </div>
            )}

            {!activeRoom ? (
              <div className="chat-empty">
                <MessageSquare size={40} />
                <div>选择一个会话开始聊天</div>
              </div>
            ) : (
              <>
                <header className="chat-header">
                  <button
                    type="button"
                    style={{ display: 'flex', alignItems: 'center', gap: 10, textAlign: 'left' }}
                    title={activeRoom.type === 'group' ? '点击查看与管理群成员' : '点击查看对方资料'}
                    onClick={() => {
                      if (activeRoom.type === 'group') {
                        setShowGroupMembers(true);
                      } else if (activeRoom.peer_uid) {
                        setProfileModal({
                          uid: activeRoom.peer_uid,
                          name: activeRoom.title,
                          avatar: activeRoom.avatar_url,
                        });
                      }
                    }}
                  >
                    <Avatar
                      name={activeRoom.title}
                      src={api.resolveUrl(activeRoom.avatar_url)}
                      size={36}
                    />
                    <div>
                      <div className="chat-header-title">{activeRoom.title || activeRoom.id}</div>
                      <div className="chat-header-sub mono">
                        {activeRoom.type === 'group' ? '群聊' : '私聊'} · {activeRoom.id}
                      </div>
                    </div>
                  </button>

                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    {showMsgSearch && (
                      <input
                        className="input"
                        style={{ width: 220, height: 32 }}
                        placeholder="搜索当前会话消息..."
                        value={msgSearch}
                        onChange={(e) => setMsgSearch(e.target.value)}
                        autoFocus
                      />
                    )}
                    <button
                      type="button"
                      className="icon-btn"
                      title="搜索消息"
                      onClick={() => {
                        setShowMsgSearch((v) => !v);
                        if (showMsgSearch) setMsgSearch('');
                      }}
                    >
                      <Search size={18} />
                    </button>
                    {activeRoom.type === 'group' && (
                      <button
                        type="button"
                        className="icon-btn"
                        title="查看与添加群成员"
                        onClick={() => setShowGroupMembers(true)}
                      >
                        <Users size={18} />
                      </button>
                    )}
                  </div>
                </header>

                <div ref={viewportRef} className="message-viewport">
                  <div
                    style={{
                      height: `${Math.round(rowVirtualizer.getTotalSize())}px`,
                      width: '100%',
                      position: 'relative',
                    }}
                  >
                    {rowVirtualizer.getVirtualItems().map((virtualRow) => {
                      const msg = activeMessages[virtualRow.index];
                      const isMine = msg.sender_uid === session.uid;
                      const quoted = msg.reply_to_id ? messageMap.get(msg.reply_to_id) : undefined;

                      return (
                        <div
                          key={msg.id || msg.client_msg_id}
                          data-index={virtualRow.index}
                          ref={rowVirtualizer.measureElement}
                          style={{
                            position: 'absolute',
                            top: `${Math.round(virtualRow.start)}px`,
                            left: 0,
                            width: '100%',
                          }}
                        >
                          <div
                            className={`msg-row ${isMine ? 'mine' : ''} ${
                              highlightMsgId === msg.id ? 'highlight' : ''
                            }`}
                          >
                            <button
                              type="button"
                              style={{ padding: 0 }}
                              title="查看用户资料"
                              onClick={() =>
                                setProfileModal({
                                  uid: msg.sender_uid,
                                  name: msg.sender_nickname,
                                  avatar: msg.sender_avatar_url,
                                })
                              }
                            >
                              <Avatar
                                name={msg.sender_nickname || String(msg.sender_uid)}
                                src={api.resolveUrl(msg.sender_avatar_url)}
                                size={34}
                              />
                            </button>
                            <div className="msg-content-col">
                              <div className="msg-meta">
                                <span>{msg.sender_nickname || `UID ${msg.sender_uid}`}</span>
                                <span>{formatShortTime(msg.created_at)}</span>
                                {msg.pending && <span>发送中...</span>}
                                {msg.failed && (
                                  <span style={{ color: 'var(--danger)' }}>发送失败</span>
                                )}
                                {msgSearch.trim() && (
                                  <button
                                    type="button"
                                    className="btn-link"
                                    style={{ padding: 0, fontSize: 11 }}
                                    onClick={() => handleLocateMessage(msg.id)}
                                  >
                                    定位到上下文
                                  </button>
                                )}
                              </div>

                              <div
                                className={`msg-bubble ${msg.revoked ? 'revoked' : ''}`}
                                onContextMenu={(e) => {
                                  if (msg.revoked || msg.pending) return;
                                  e.preventDefault();
                                  setContextMenu({ x: e.clientX, y: e.clientY, msg });
                                }}
                              >
                                {msg.revoked ? (
                                  <span>此消息已撤回</span>
                                ) : (
                                  <>
                                    {quoted && (
                                      <div className="msg-reply-quote">
                                        回复 {quoted.sender_nickname}：
                                        {quoted.revoked ? '已撤回' : quoted.text || '[附件]'}
                                      </div>
                                    )}
                                    {msg.text && <div>{renderMessageText(msg.text)}</div>}
                                    {msg.attachments && msg.attachments.length > 0 && (
                                      <div className="msg-attachments">
                                        {msg.attachments.map((att) => {
                                          const mediaUrl = api.resolveMediaUrl(att.id);
                                          if (att.kind === 'image') {
                                            return (
                                              <img
                                                key={att.id}
                                                src={mediaUrl}
                                                alt={att.name || '图片'}
                                                className="msg-image"
                                                onClick={() =>
                                                  setLightbox({
                                                    src: mediaUrl,
                                                    filename: att.name || 'qingyu-image.png',
                                                  })
                                                }
                                              />
                                            );
                                          }
                                          if (att.kind === 'voice') {
                                            return (
                                              <VoiceBubble
                                                key={att.id}
                                                mediaId={att.id}
                                                src={mediaUrl}
                                                duration={att.duration}
                                                transcript={transcripts[att.id]}
                                                transcribing={transcribingIds.has(att.id)}
                                                onTranscribe={(id) => void handleTranscribe(id)}
                                              />
                                            );
                                          }
                                          return (
                                            <a
                                              key={att.id}
                                              href={mediaUrl}
                                              className="msg-file-link"
                                              onClick={(e) => {
                                                e.preventDefault();
                                                if (window.qingyuAPI) {
                                                  void window.qingyuAPI.saveMediaAs({
                                                    url: mediaUrl,
                                                    filename: att.name || `file_${att.id}`,
                                                  });
                                                } else {
                                                  window.open(
                                                    mediaUrl,
                                                    '_blank',
                                                    'noopener,noreferrer',
                                                  );
                                                }
                                              }}
                                            >
                                              <FileText size={15} />
                                              <span>{att.name || `附件 ${att.id}`}</span>
                                            </a>
                                          );
                                        })}
                                      </div>
                                    )}
                                  </>
                                )}
                              </div>

                              {!msg.revoked && !msg.pending && (
                                <div className="msg-actions">
                                  <button
                                    type="button"
                                    className="msg-action-btn"
                                    onClick={() => setReplyTo(msg)}
                                  >
                                    <Reply
                                      size={12}
                                      style={{ verticalAlign: '-2px', marginRight: 2 }}
                                    />
                                    回复
                                  </button>
                                  {isMine && msg.seq > 0 && (
                                    <button
                                      type="button"
                                      className="msg-action-btn"
                                      onClick={() => void handleRevoke(msg)}
                                    >
                                      <RotateCcw
                                        size={12}
                                        style={{ verticalAlign: '-2px', marginRight: 2 }}
                                      />
                                      撤回
                                    </button>
                                  )}
                                </div>
                              )}
                            </div>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                </div>

                {/* 输入区（含待发送预览栏、录音条、表情包浮层） */}
                <div className="composer-wrap" style={{ position: 'relative' }}>
                  {showStickerPanel && (
                    <StickerPanel
                      api={api}
                      stickers={stickers}
                      onPickEmoji={(emoji) => setDraft((prev) => prev + emoji)}
                      onSendSticker={(sticker) => void handleSendSticker(sticker)}
                      onAddSticker={handleAddSticker}
                      onDeleteSticker={handleDeleteSticker}
                      onClose={() => setShowStickerPanel(false)}
                    />
                  )}

                  {replyTo && (
                    <div className="reply-banner">
                      <span>
                        回复 {replyTo.sender_nickname}：{replyTo.text || '[附件]'}
                      </span>
                      <button
                        type="button"
                        className="icon-btn"
                        style={{ width: 24, height: 24 }}
                        onClick={() => setReplyTo(null)}
                      >
                        <X size={14} />
                      </button>
                    </div>
                  )}

                  {pendingFiles.length > 0 && (
                    <div className="pending-bar">
                      {pendingFiles.map((item) => (
                        <div key={item.localId} className="pending-chip">
                          {item.previewUrl ? (
                            <img src={item.previewUrl} alt={item.file.name} className="pending-thumb" />
                          ) : (
                            <FileText size={16} />
                          )}
                          <span
                            style={{
                              overflow: 'hidden',
                              textOverflow: 'ellipsis',
                              whiteSpace: 'nowrap',
                              maxWidth: 130,
                            }}
                          >
                            {item.file.name}
                          </span>
                          <button
                            type="button"
                            className="pending-remove"
                            title="移除"
                            onClick={() => removePendingFile(item.localId)}
                          >
                            <X size={11} />
                          </button>
                        </div>
                      ))}
                    </div>
                  )}

                  {recording && (
                    <div className="recording-bar">
                      <span>正在录音... {recordSeconds}s</span>
                      <div style={{ display: 'flex', gap: 8 }}>
                        <button
                          type="button"
                          className="btn-secondary"
                          style={{ height: 30 }}
                          onClick={() => stopVoiceRecording(true)}
                        >
                          取消
                        </button>
                        <button
                          type="button"
                          className="btn-primary"
                          style={{ width: 'auto', height: 30, padding: '0 12px' }}
                          onClick={() => stopVoiceRecording(false)}
                        >
                          <Square size={12} /> 停止并发送
                        </button>
                      </div>
                    </div>
                  )}

                  <div className="composer-toolbar">
                    <div style={{ display: 'flex', gap: 4 }}>
                      <input
                        ref={imageInputRef}
                        type="file"
                        accept="image/*"
                        multiple
                        style={{ display: 'none' }}
                        onChange={(e) => {
                          if (e.target.files) enqueueFiles(e.target.files, 'image');
                          e.target.value = '';
                        }}
                      />
                      <input
                        ref={fileInputRef}
                        type="file"
                        multiple
                        style={{ display: 'none' }}
                        onChange={(e) => {
                          if (e.target.files) enqueueFiles(e.target.files, 'file');
                          e.target.value = '';
                        }}
                      />
                      <button
                        type="button"
                        className="icon-btn"
                        title="表情与自定义表情包"
                        onClick={(e) => {
                          e.stopPropagation();
                          setShowStickerPanel((v) => !v);
                        }}
                      >
                        <Smile size={18} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        title="添加图片（也支持拖入窗口或 Ctrl+V 粘贴）"
                        disabled={uploading}
                        onClick={() => imageInputRef.current?.click()}
                      >
                        <ImageIcon size={18} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        title="添加文件"
                        disabled={uploading}
                        onClick={() => fileInputRef.current?.click()}
                      >
                        <Paperclip size={18} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        title={recording ? '停止并发送语音' : '录制语音消息'}
                        disabled={uploading}
                        onClick={() =>
                          recording ? stopVoiceRecording(false) : void startVoiceRecording()
                        }
                      >
                        <Mic size={18} color={recording ? 'var(--danger)' : undefined} />
                      </button>
                    </div>
                    <div className="field-hint" style={{ margin: 0 }}>
                      {uploading ? '正在上传...' : 'Enter 发送，Shift + Enter 换行，支持拖入文件'}
                    </div>
                  </div>

                  <div className="composer-row">
                    <textarea
                      className="composer-textarea"
                      placeholder={`发送消息给 ${activeRoom.title || activeRoom.id}...`}
                      value={draft}
                      onChange={(e) => setDraft(e.target.value)}
                      onKeyDown={(e) => {
                        if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing) {
                          e.preventDefault();
                          void handleSendComposite();
                        }
                      }}
                      onPaste={(e) => {
                        const items = e.clipboardData?.items;
                        if (!items) return;
                        const pastedFiles: File[] = [];
                        for (const item of Array.from(items)) {
                          if (item.kind === 'file') {
                            const f = item.getAsFile();
                            if (f) pastedFiles.push(f);
                          }
                        }
                        if (pastedFiles.length > 0) {
                          e.preventDefault();
                          enqueueFiles(pastedFiles);
                        }
                      }}
                    />
                    <button
                      type="button"
                      className="send-btn"
                      disabled={(!draft.trim() && pendingFiles.length === 0) || uploading}
                      onClick={() => void handleSendComposite()}
                    >
                      <Send size={16} />
                      <span>发送</span>
                    </button>
                  </div>
                </div>
              </>
            )}
          </main>
        </>
      )}

      {/* 会话列表右键菜单 */}
      {roomContextMenu && (
        <div
          className="context-menu"
          style={{
            left: Math.min(roomContextMenu.x, window.innerWidth - 170),
            top: Math.min(roomContextMenu.y, window.innerHeight - 130),
          }}
          onClick={(e) => e.stopPropagation()}
        >
          {roomContextMenu.room.unread_count > 0 && (
            <button
              type="button"
              className="context-menu-item"
              onClick={() => {
                void markRoomRead(roomContextMenu.room.id, roomContextMenu.room.last_seq);
                setRoomContextMenu(null);
              }}
            >
              <MessageSquare size={14} /> 标记为已读
            </button>
          )}
          <button
            type="button"
            className="context-menu-item danger"
            onClick={() => {
              handleRemoveRoomLocally(roomContextMenu.room);
              setRoomContextMenu(null);
            }}
          >
            <Trash2 size={14} /> 删除会话
          </button>
        </div>
      )}

      {/* 消息气泡右键菜单 */}
      {contextMenu && (
        <div
          className="context-menu"
          style={{
            left: Math.min(contextMenu.x, window.innerWidth - 170),
            top: Math.min(contextMenu.y, window.innerHeight - 190),
          }}
          onClick={(e) => e.stopPropagation()}
        >
          {contextMenu.msg.text && (
            <button
              type="button"
              className="context-menu-item"
              onClick={() => {
                void navigator.clipboard?.writeText(contextMenu.msg.text);
                onNotify('已复制文字');
                setContextMenu(null);
              }}
            >
              <Copy size={14} /> 复制文字
            </button>
          )}
          <button
            type="button"
            className="context-menu-item"
            onClick={() => {
              setReplyTo(contextMenu.msg);
              setContextMenu(null);
            }}
          >
            <Reply size={14} /> 引用回复
          </button>
          {contextMenu.msg.attachments?.find((a) => a.kind === 'voice') && (
            <button
              type="button"
              className="context-menu-item"
              onClick={() => {
                const voice = contextMenu.msg.attachments.find((a) => a.kind === 'voice');
                if (voice) void handleTranscribe(voice.id);
                setContextMenu(null);
              }}
            >
              <FileText size={14} /> 语音转文字
            </button>
          )}
          {contextMenu.msg.sender_uid === session.uid && contextMenu.msg.seq > 0 && (
            <button
              type="button"
              className="context-menu-item danger"
              onClick={() => {
                void handleRevoke(contextMenu.msg);
                setContextMenu(null);
              }}
            >
              <RotateCcw size={14} /> 撤回消息
            </button>
          )}
          <button
            type="button"
            className="context-menu-item danger"
            onClick={() => {
              handleLocalHideMessage(contextMenu.msg.id);
              setContextMenu(null);
            }}
          >
            <Trash2 size={14} /> 仅本地删除
          </button>
        </div>
      )}

      {/* 应用内图片全屏灯箱 */}
      {lightbox && (
        <ImageLightbox
          src={lightbox.src}
          filename={lightbox.filename}
          onClose={() => setLightbox(null)}
          onNotify={onNotify}
        />
      )}

      {/* 群成员查看与管理弹窗 */}
      {showGroupMembers && activeRoom && activeRoom.type === 'group' && (
        <GroupMembersModal
          api={api}
          room={activeRoom}
          myUid={session.uid}
          onClose={() => setShowGroupMembers(false)}
          onViewUser={(uid, name, avatar) => {
            setShowGroupMembers(false);
            setProfileModal({ uid, name, avatar });
          }}
          onLeftGroup={(leftRoomId) => {
            if (activeRoomId === leftRoomId) setActiveRoomId(null);
            void refreshRooms();
          }}
          onNotify={onNotify}
        />
      )}

      {/* 好友/用户资料弹窗 */}
      {profileModal && (
        <UserProfileModal
          api={api}
          uid={profileModal.uid}
          myUid={session.uid}
          fallbackName={profileModal.name}
          fallbackAvatar={profileModal.avatar}
          onClose={() => setProfileModal(null)}
          onOpenRoom={(roomId) => void handleOpenRoomFromContacts(roomId)}
          onNotify={onNotify}
        />
      )}

      {/* 账号、外观与关于更新弹窗 */}
      {showSettings && (
        <SettingsModal
          api={api}
          server={server}
          user={session.user}
          appVersion={appVersion}
          prefs={prefs}
          onPrefsChange={onPrefsChange}
          onClose={() => setShowSettings(false)}
          onUserUpdated={onUserUpdated}
          onLogout={() => {
            setShowSettings(false);
            void api.logout().catch(() => undefined);
            onLogout();
          }}
          onSwitchServer={() => {
            setShowSettings(false);
            onSwitchServer();
          }}
          onNotify={onNotify}
        />
      )}
    </div>
  );
};
