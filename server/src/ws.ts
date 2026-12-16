import type http from 'node:http';
import type { DatabaseSync } from 'node:sqlite';
import { WebSocket, WebSocketServer } from 'ws';

import { authenticateToken, type AuthContext } from './auth.js';
import { appendMessage, type AttachmentRef, type MessageDTO } from './messages.js';
import { getRoomMemberUids, markRoomRead } from './rooms.js';

const AUTH_TIMEOUT_MS = 10_000;
const HEARTBEAT_INTERVAL_MS = 30_000;

interface ClientSession {
  ws: WebSocket;
  auth: AuthContext | null;
  alive: boolean;
  authTimer: NodeJS.Timeout | null;
}

export class QingyuWsGateway {
  private readonly db: DatabaseSync;
  private readonly wss: WebSocketServer;
  private readonly sessions = new Map<WebSocket, ClientSession>();
  private readonly socketsByUid = new Map<number, Set<WebSocket>>();
  private readonly heartbeatTimer: NodeJS.Timeout;

  constructor(server: http.Server, db: DatabaseSync) {
    this.db = db;
    this.wss = new WebSocketServer({ server, path: '/ws' });

    this.wss.on('connection', (ws) => {
      this.onConnection(ws);
    });

    this.heartbeatTimer = setInterval(() => {
      for (const session of this.sessions.values()) {
        if (!session.alive) {
          session.ws.terminate();
          continue;
        }
        session.alive = false;
        try {
          session.ws.ping();
        } catch {
          session.ws.terminate();
        }
      }
    }, HEARTBEAT_INTERVAL_MS);
    this.heartbeatTimer.unref();
  }

  private onConnection(ws: WebSocket): void {
    const session: ClientSession = {
      ws,
      auth: null,
      alive: true,
      authTimer: setTimeout(() => {
        if (!session.auth) {
          this.send(ws, { type: 'auth.error', error: '首帧鉴权超时' });
          ws.close(4001, 'Auth timeout');
        }
      }, AUTH_TIMEOUT_MS),
    };
    this.sessions.set(ws, session);

    ws.on('pong', () => {
      session.alive = true;
    });

    ws.on('message', (raw) => {
      session.alive = true;
      void this.onMessage(session, raw.toString('utf8'));
    });

    ws.on('close', () => {
      this.cleanupSession(session);
    });

    ws.on('error', () => {
      this.cleanupSession(session);
    });
  }

  private async onMessage(session: ClientSession, text: string): Promise<void> {
    let frame: Record<string, unknown>;
    try {
      const parsed = JSON.parse(text);
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        this.send(session.ws, { type: 'error', error: 'WS 消息必须为 JSON 对象' });
        return;
      }
      frame = parsed as Record<string, unknown>;
    } catch {
      this.send(session.ws, { type: 'error', error: 'JSON 解析失败' });
      return;
    }

    const type = String(frame.type ?? '');

    if (type === 'ping') {
      this.send(session.ws, { type: 'pong', ts: Date.now() });
      return;
    }

    // 首帧鉴权
    if (!session.auth) {
      if (type !== 'auth') {
        this.send(session.ws, { type: 'auth.error', error: '首帧必须发送 auth 鉴权事件' });
        session.ws.close(4001, 'Auth required');
        return;
      }
      const token = String(frame.token ?? '');
      const auth = authenticateToken(this.db, token);
      if (!auth) {
        this.send(session.ws, { type: 'auth.error', error: '无效或已失效的设备 token' });
        session.ws.close(4001, 'Invalid token');
        return;
      }
      if (session.authTimer) {
        clearTimeout(session.authTimer);
        session.authTimer = null;
      }
      session.auth = auth;
      let set = this.socketsByUid.get(auth.uid);
      if (!set) {
        set = new Set<WebSocket>();
        this.socketsByUid.set(auth.uid, set);
      }
      set.add(session.ws);

      this.send(session.ws, {
        type: 'auth.ok',
        uid: auth.uid,
        role: auth.role,
        device_id: auth.deviceId,
      });
      return;
    }

    // 已鉴权后的业务事件（供客户端与 90001 号 DSH Bot 使用）
    if (type === 'read.sync') {
      try {
        const roomId = String(frame.room_id ?? '').trim();
        const readSeq = Number(frame.read_seq);
        const synced = await markRoomRead(this.db, roomId, session.auth.uid, readSeq);
        this.broadcastReadSync(synced);
      } catch (err) {
        this.send(session.ws, {
          type: 'error',
          error: err instanceof Error ? err.message : '已读同步失败',
        });
      }
      return;
    }

    if (type === 'msg.send') {
      try {
        const roomId = String(frame.room_id ?? '').trim();
        const clientMsgId = String(frame.client_msg_id ?? '').trim();
        const msgText = String(frame.text ?? '');
        const replyToId = frame.reply_to_id ? String(frame.reply_to_id) : null;
        const attachments = Array.isArray(frame.attachments)
          ? (frame.attachments as AttachmentRef[])
          : [];

        const result = await appendMessage(this.db, {
          roomId,
          senderUid: session.auth.uid,
          clientMsgId,
          replyToId,
          text: msgText,
          attachments,
        });

        this.send(session.ws, {
          type: 'msg.ack',
          client_msg_id: clientMsgId,
          room_id: roomId,
          id: result.message.id,
          seq: result.seq,
          duplicated: result.duplicated,
        });

        if (!result.duplicated) {
          this.broadcastNewMessage(roomId, result.message);
        }
      } catch (err) {
        this.send(session.ws, {
          type: 'error',
          client_msg_id: frame.client_msg_id ?? null,
          error: err instanceof Error ? err.message : '发送消息失败',
        });
      }
      return;
    }

    this.send(session.ws, { type: 'error', error: `不支持的事件类型：${type}` });
  }

  private cleanupSession(session: ClientSession): void {
    if (session.authTimer) {
      clearTimeout(session.authTimer);
      session.authTimer = null;
    }
    this.sessions.delete(session.ws);
    if (session.auth) {
      const set = this.socketsByUid.get(session.auth.uid);
      if (set) {
        set.delete(session.ws);
        if (set.size === 0) {
          this.socketsByUid.delete(session.auth.uid);
        }
      }
    }
  }

  private send(ws: WebSocket, payload: unknown): void {
    if (ws.readyState === WebSocket.OPEN) {
      ws.send(JSON.stringify(payload));
    }
  }

  broadcastUser(uid: number, payload: unknown): void {
    const sockets = this.socketsByUid.get(uid);
    if (!sockets) return;
    const raw = JSON.stringify(payload);
    for (const ws of sockets) {
      if (ws.readyState === WebSocket.OPEN) {
        ws.send(raw);
      }
    }
  }

  broadcastRoom(roomId: string, payload: unknown): void {
    const memberUids = getRoomMemberUids(this.db, roomId);
    const raw = JSON.stringify(payload);
    for (const uid of memberUids) {
      const sockets = this.socketsByUid.get(uid);
      if (!sockets) continue;
      for (const ws of sockets) {
        if (ws.readyState === WebSocket.OPEN) {
          ws.send(raw);
        }
      }
    }
  }

  broadcastNewMessage(roomId: string, message: MessageDTO): void {
    this.broadcastRoom(roomId, {
      type: 'msg.new',
      room_id: roomId,
      message,
    });
  }

  broadcastMessageRevoke(payload: {
    id: string;
    room_id: string;
    seq: number;
    deleted_at: number;
    revoked_by: number;
  }): void {
    this.broadcastRoom(payload.room_id, {
      type: 'msg.revoke',
      ...payload,
    });
  }

  broadcastReadSync(payload: { room_id: string; uid: number; read_seq: number }): void {
    this.broadcastUser(payload.uid, {
      type: 'read.sync',
      ...payload,
    });
  }

  broadcastProfileSync(user: {
    uid: number;
    role: string;
    nickname: string;
    avatar_url: string;
    created_at: number;
  }): void {
    // Bot 资料变更仅推送给已添加该 Bot 为好友的 UID，严禁向全服或非好友广播；
    // 普通用户资料变更推送给自己所有在线设备 + 同一会话的在线联系人。
    const peers =
      user.role === 'bot'
        ? (this.db
            .prepare(`
              SELECT CASE WHEN requester_uid = ? THEN addressee_uid ELSE requester_uid END AS uid
              FROM friendships
              WHERE status = 'accepted'
                AND (requester_uid = ? OR addressee_uid = ?)
            `)
            .all(user.uid, user.uid, user.uid) as Array<{ uid: number }>)
        : (this.db
            .prepare(`
              SELECT DISTINCT rm2.uid
              FROM room_members rm1
              JOIN room_members rm2 ON rm1.room_id = rm2.room_id
              WHERE rm1.uid = ?
            `)
            .all(user.uid) as Array<{ uid: number }>);

    const targetUids = new Set<number>([user.uid]);
    for (const row of peers) {
      targetUids.add(row.uid);
    }

    const raw = JSON.stringify({
      type: 'profile.sync',
      user,
    });
    for (const targetUid of targetUids) {
      const sockets = this.socketsByUid.get(targetUid);
      if (!sockets) continue;
      for (const ws of sockets) {
        if (ws.readyState === WebSocket.OPEN) {
          ws.send(raw);
        }
      }
    }
  }

  disconnectUser(uid: number, reason = 'Session invalidated'): void {
    const sockets = this.socketsByUid.get(uid);
    if (!sockets) return;
    for (const ws of [...sockets]) {
      try {
        ws.close(4003, reason);
      } catch {
        ws.terminate();
      }
    }
  }

  close(): void {
    clearInterval(this.heartbeatTimer);
    this.wss.close();
  }
}
