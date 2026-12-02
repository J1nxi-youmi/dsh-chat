import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useVirtualizer } from '@tanstack/react-virtual';
import {
  FileText,
  Image as ImageIcon,
  MessageSquare,
  Paperclip,
  RefreshCw,
  Reply,
  RotateCcw,
  Search,
  Send,
  Settings,
  Users,
  X,
} from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import {
  getCachedMessages,
  getCachedRooms,
  saveCachedMessages,
  saveCachedRooms,
} from '../services/storage';
import { QingyuWsClient } from '../services/ws';
import type {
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
import { SettingsModal } from './SettingsModal';
import { SocialModal } from './SocialModal';

interface ChatLayoutProps {
  server: ServerProfile;
  session: SessionData;
  onUserUpdated: (user: UserProfile) => void;
  onLogout: (reason?: string) => void;
  onSwitchServer: () => void;
  onNotify: (text: string) => void;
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
    // 若服务端回来了正式 seq，移除对应的 pending 乐观消息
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
  onUserUpdated,
  onLogout,
  onSwitchServer,
  onNotify,
}) => {
  const api = useMemo(
    () => new QingyuApiClient(server.apiBase, session.token),
    [server.apiBase, session.token],
  );

  const [rooms, setRooms] = useState<RoomItem[]>([]);
  const [activeRoomId, setActiveRoomId] = useState<string | null>(null);
  const [messagesByRoom, setMessagesByRoom] = useState<Record<string, MessageDTO[]>>({});
  const [wsState, setWsState] = useState<WsConnectionState>('disconnected');

  const [roomSearch, setRoomSearch] = useState('');
  const [msgSearch, setMsgSearch] = useState('');
  const [showMsgSearch, setShowMsgSearch] = useState(false);
  const [draft, setDraft] = useState('');
  const [replyTo, setReplyTo] = useState<MessageDTO | null>(null);
  const [uploading, setUploading] = useState(false);

  const [showSocial, setShowSocial] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [pendingFriendCount, setPendingFriendCount] = useState(0);

  const activeRoomIdRef = useRef<string | null>(null);
  const messagesRef = useRef<Record<string, MessageDTO[]>>({});
  const roomsRef = useRef<RoomItem[]>([]);
  const wsClientRef = useRef<QingyuWsClient | null>(null);

  const viewportRef = useRef<HTMLDivElement>(null);
  const imageInputRef = useRef<HTMLInputElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  activeRoomIdRef.current = activeRoomId;
  messagesRef.current = messagesByRoom;
  roomsRef.current = rooms;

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
        // ignore transient read sync error
      }
    },
    [api],
  );

  const syncRoomIncremental = useCallback(
    async (roomId: string) => {
      // 先加载本地缓存实现 0ms 首屏
      let localList = messagesRef.current[roomId];
      if (!localList) {
        localList = await getCachedMessages(server.host, roomId);
        if (localList.length > 0) {
          setMessagesByRoom((prev) =>
            prev[roomId] ? prev : { ...prev, [roomId]: localList! },
          );
        }
      }

      let cursor = localList.reduce((max, m) => (m.seq > max ? m.seq : max), 0);
      let hasMore = true;
      let latestList = localList;

      try {
        while (hasMore) {
          const res = await api.fetchMessages(roomId, cursor, 100);
          const batch = res.items ?? [];
          if (batch.length > 0) {
            latestList = mergeMessages(latestList, batch);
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

  // 初始化：先读缓存，再刷新资料、房间与好友红点
  useEffect(() => {
    let cancelled = false;
    const bootstrap = async () => {
      const cached = await getCachedRooms(server.host);
      if (!cancelled && cached.length > 0) {
        setRooms(cached);
        setActiveRoomId((prev) => prev ?? cached[0].id);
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

  // 切换当前房间时增量同步
  useEffect(() => {
    if (!activeRoomId) return;
    setReplyTo(null);
    void syncRoomIncremental(activeRoomId);
  }, [activeRoomId, syncRoomIncremental]);

  // 系统通知点击直达对应会话
  useEffect(() => {
    if (!window.qingyuAPI) return;
    return window.qingyuAPI.onNotificationClick(({ roomId }) => {
      if (roomId) {
        setActiveRoomId(roomId);
      }
    });
  }, []);

  // WebSocket 生命周期与实时事件处理
  useEffect(() => {
    const client = new QingyuWsClient(server.wsUrl, session.token, {
      onStateChange: (state) => {
        setWsState(state);
        if (state === 'connected') {
          void refreshRooms();
          if (activeRoomIdRef.current) {
            void syncRoomIncremental(activeRoomIdRef.current);
          }
        }
      },
      onAuthError: (msg) => {
        onLogout(msg);
      },
      onEvent: (event: WsIncomingEvent) => {
        if (event.type === 'msg.new') {
          const msg = event.message;
          const roomId = event.room_id || msg.room_id;
          const existing = messagesRef.current[roomId] ?? [];
          const localMax = existing.reduce((max, item) => (item.seq > max ? item.seq : max), 0);

          if (localMax === 0 || msg.seq === localMax + 1 || msg.seq <= localMax) {
            updateRoomMessages(roomId, (prev) => mergeMessages(prev, [msg]));
          } else {
            // 出现 seq 空洞，按规范拉一次 fetchSince 补齐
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

          // 窗口未聚焦且非自己发的消息，触发 Windows 系统原生通知
          if (msg.sender_uid !== session.uid && window.qingyuAPI) {
            void window.qingyuAPI.isFocused().then((focused) => {
              if (!focused) {
                const room = roomsRef.current.find((r) => r.id === roomId);
                const title = room?.title || msg.sender_nickname || '青屿新消息';
                const preview = msg.revoked
                  ? '撤回了一条消息'
                  : msg.text || (msg.attachments?.length ? '[附件]' : '发来一条消息');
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
              r.id === event.room_id && r.last_message?.id === event.id
                ? {
                    ...r,
                    last_message: { ...r.last_message, revoked: true, text: '' },
                  }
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
    const q = roomSearch.trim().toLowerCase();
    if (!q) return rooms;
    return rooms.filter(
      (r) => r.title.toLowerCase().includes(q) || r.id.toLowerCase().includes(q),
    );
  }, [rooms, roomSearch]);

  const activeMessages = useMemo(() => {
    const raw = activeRoomId ? (messagesByRoom[activeRoomId] ?? []) : [];
    const q = msgSearch.trim().toLowerCase();
    if (!q) return raw;
    return raw.filter(
      (m) =>
        !m.revoked &&
        (m.text.toLowerCase().includes(q) || m.sender_nickname.toLowerCase().includes(q)),
    );
  }, [activeRoomId, messagesByRoom, msgSearch]);

  const messageMap = useMemo(() => {
    const map = new Map<string, MessageDTO>();
    const raw = activeRoomId ? (messagesByRoom[activeRoomId] ?? []) : [];
    for (const m of raw) {
      map.set(m.id, m);
    }
    return map;
  }, [activeRoomId, messagesByRoom]);

  const rowVirtualizer = useVirtualizer({
    count: activeMessages.length,
    getScrollElement: () => viewportRef.current,
    estimateSize: () => 84,
    overscan: 10,
  });

  // 新消息到达时自动滚到底部
  const lastMessageKey =
    activeMessages.length > 0
      ? `${activeRoomId}:${activeMessages[activeMessages.length - 1].id}:${activeMessages.length}`
      : '';
  useEffect(() => {
    if (!activeRoomId || activeMessages.length === 0 || msgSearch.trim()) return;
    rowVirtualizer.scrollToIndex(activeMessages.length - 1, { align: 'end' });
  }, [lastMessageKey, activeRoomId, msgSearch]);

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

  const handleUploadAndSend = async (file: File, forceKind?: 'image' | 'file') => {
    if (!activeRoomId || uploading) return;
    const kind: 'image' | 'file' =
      forceKind ?? (file.type.startsWith('image/') ? 'image' : 'file');
    const maxBytes = kind === 'image' ? 10 * 1024 * 1024 : 20 * 1024 * 1024;
    if (file.size > maxBytes) {
      onNotify(kind === 'image' ? '图片不能超过 10MB' : '文件不能超过 20MB');
      return;
    }

    setUploading(true);
    try {
      const uploaded = await api.uploadMedia(file, kind);
      await sendPayload(draft, [
        {
          id: uploaded.id,
          kind: uploaded.kind,
          name: uploaded.name,
          mime: uploaded.mime,
          size: uploaded.size,
        },
      ]);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '附件上传失败');
    } finally {
      setUploading(false);
    }
  };

  const handleRevoke = async (msg: MessageDTO) => {
    if (!activeRoomId || !msg.id) return;
    try {
      await api.revokeMessage(activeRoomId, msg.id);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '撤回失败');
    }
  };

  const handleOpenRoomFromModal = async (roomId: string) => {
    await refreshRooms();
    setActiveRoomId(roomId);
  };

  const wsLabel =
    wsState === 'connected' ? '已连接' : wsState === 'connecting' ? '连接中...' : '已断开';

  return (
    <div className="chat-shell">
      {/* 左侧会话栏 */}
      <aside className="sidebar">
        <div className="sidebar-top">
          <button
            type="button"
            className="me-trigger"
            onClick={() => setShowSettings(true)}
            title="账号与设置"
          >
            <Avatar
              name={session.user.nickname}
              src={api.resolveUrl(session.user.avatar_url)}
              size={38}
            />
            <div className="me-meta">
              <div className="me-name">{session.user.nickname}</div>
              <div className="me-sub">
                <span className={`status-dot ${wsState}`} />
                <span>{wsLabel}</span>
                <span className="mono">#{session.uid}</span>
              </div>
            </div>
          </button>

          <div style={{ display: 'flex', gap: 4 }}>
            <button
              type="button"
              className="icon-btn"
              title="好友与群聊"
              onClick={() => setShowSocial(true)}
            >
              <Users size={18} />
              {pendingFriendCount > 0 && <span className="badge-dot" />}
            </button>
            <button
              type="button"
              className="icon-btn"
              title="刷新会话"
              onClick={() => void refreshRooms()}
            >
              <RefreshCw size={17} />
            </button>
            <button
              type="button"
              className="icon-btn"
              title="设置"
              onClick={() => setShowSettings(true)}
            >
              <Settings size={18} />
            </button>
          </div>
        </div>

        <div className="sidebar-search">
          <input
            className="input"
            placeholder="筛选会话..."
            value={roomSearch}
            onChange={(e) => setRoomSearch(e.target.value)}
          />
        </div>

        <div className="room-list">
          {filteredRooms.length === 0 ? (
            <div className="field-hint" style={{ textAlign: 'center', padding: 20 }}>
              暂无会话，点击右上角「好友与群聊」发起聊天。
            </div>
          ) : (
            filteredRooms.map((room) => {
              const last = room.last_message;
              const preview = !last
                ? '暂无消息'
                : last.revoked
                  ? '已撤回一条消息'
                  : last.text || (last.attachments?.length ? '[附件]' : '');
              return (
                <button
                  key={room.id}
                  type="button"
                  className={`room-item ${room.id === activeRoomId ? 'active' : ''}`}
                  onClick={() => setActiveRoomId(room.id)}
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

      {/* 右侧聊天主区域 */}
      <main className="chat-main">
        {!activeRoom ? (
          <div className="chat-empty">
            <MessageSquare size={40} />
            <div>选择一个会话开始聊天</div>
          </div>
        ) : (
          <>
            <header className="chat-header">
              <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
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
              </div>

              <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                {showMsgSearch && (
                  <input
                    className="input"
                    style={{ width: 200, height: 32 }}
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
                      <div className={`msg-row ${isMine ? 'mine' : ''}`}>
                        <Avatar
                          name={msg.sender_nickname || String(msg.sender_uid)}
                          src={api.resolveUrl(msg.sender_avatar_url)}
                          size={34}
                        />
                        <div className="msg-content-col">
                          <div className="msg-meta">
                            <span>{msg.sender_nickname || `UID ${msg.sender_uid}`}</span>
                            <span>{formatShortTime(msg.created_at)}</span>
                            {msg.pending && <span>发送中...</span>}
                            {msg.failed && <span style={{ color: 'var(--danger)' }}>发送失败</span>}
                          </div>

                          <div className={`msg-bubble ${msg.revoked ? 'revoked' : ''}`}>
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
                                            onClick={() => {
                                              if (window.qingyuAPI) {
                                                void window.qingyuAPI.openExternal(mediaUrl);
                                              } else {
                                                window.open(mediaUrl, '_blank', 'noopener,noreferrer');
                                              }
                                            }}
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
                                              void window.qingyuAPI.openExternal(mediaUrl);
                                            } else {
                                              window.open(mediaUrl, '_blank', 'noopener,noreferrer');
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
                                <Reply size={12} style={{ verticalAlign: '-2px', marginRight: 2 }} />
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

            <div className="composer-wrap">
              {replyTo && (
                <div className="reply-banner">
                  <span>
                    回复 {replyTo.sender_nickname}：{replyTo.text || '[附件]'}
                  </span>
                  <button type="button" className="icon-btn" onClick={() => setReplyTo(null)}>
                    <X size={14} />
                  </button>
                </div>
              )}

              <div className="composer-toolbar">
                <div style={{ display: 'flex', gap: 4 }}>
                  <input
                    ref={imageInputRef}
                    type="file"
                    accept="image/*"
                    style={{ display: 'none' }}
                    onChange={(e) => {
                      const f = e.target.files?.[0];
                      e.target.value = '';
                      if (f) void handleUploadAndSend(f, 'image');
                    }}
                  />
                  <input
                    ref={fileInputRef}
                    type="file"
                    style={{ display: 'none' }}
                    onChange={(e) => {
                      const f = e.target.files?.[0];
                      e.target.value = '';
                      if (f) void handleUploadAndSend(f, 'file');
                    }}
                  />
                  <button
                    type="button"
                    className="icon-btn"
                    title="发送图片（也可直接 Ctrl+V 粘贴）"
                    disabled={uploading}
                    onClick={() => imageInputRef.current?.click()}
                  >
                    <ImageIcon size={18} />
                  </button>
                  <button
                    type="button"
                    className="icon-btn"
                    title="发送文件"
                    disabled={uploading}
                    onClick={() => fileInputRef.current?.click()}
                  >
                    <Paperclip size={18} />
                  </button>
                </div>
                <div className="field-hint" style={{ margin: 0 }}>
                  {uploading ? '正在上传附件...' : 'Enter 发送，Shift + Enter 换行'}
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
                      void sendPayload(draft);
                    }
                  }}
                  onPaste={(e) => {
                    const items = e.clipboardData?.items;
                    if (!items) return;
                    for (const item of Array.from(items)) {
                      if (item.type.startsWith('image/')) {
                        const file = item.getAsFile();
                        if (file) {
                          e.preventDefault();
                          void handleUploadAndSend(file, 'image');
                          break;
                        }
                      }
                    }
                  }}
                />
                <button
                  type="button"
                  className="send-btn"
                  disabled={!draft.trim() || uploading}
                  onClick={() => void sendPayload(draft)}
                >
                  <Send size={16} />
                  <span>发送</span>
                </button>
              </div>
            </div>
          </>
        )}
      </main>

      {showSocial && (
        <SocialModal
          api={api}
          myUid={session.uid}
          onClose={() => setShowSocial(false)}
          onOpenRoom={(roomId) => void handleOpenRoomFromModal(roomId)}
          onNotify={onNotify}
        />
      )}

      {showSettings && (
        <SettingsModal
          api={api}
          server={server}
          user={session.user}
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
