import type { DatabaseSync } from 'node:sqlite';

import { newId } from './crypto.js';
import { runWriteTx } from './db.js';
import { HttpError } from './http-utils.js';
import { assertRoomMember } from './rooms.js';

export interface AttachmentRef {
  id: string;
  kind: 'image' | 'voice' | 'file' | 'video';
}

export interface NewMessageInput {
  id?: string;
  roomId: string;
  senderUid: number;
  clientMsgId: string;
  replyToId?: string | null;
  text: string;
  attachments?: AttachmentRef[];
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
  attachments: AttachmentRef[];
  created_at: number;
  edited_at: number | null;
  deleted_at: number | null;
  revoked: boolean;
}

interface MessageJoinRow {
  id: string;
  room_id: string;
  seq: number;
  sender_uid: number;
  sender_nickname: string | null;
  sender_avatar_url: string | null;
  client_msg_id: string;
  reply_to_id: string | null;
  text: string;
  attachments_json: string;
  created_at: number;
  edited_at: number | null;
  deleted_at: number | null;
}

function parseAttachments(raw: string): AttachmentRef[] {
  try {
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed
      .filter(
        (item): item is AttachmentRef =>
          Boolean(item) &&
          typeof item === 'object' &&
          typeof (item as AttachmentRef).id === 'string' &&
          typeof (item as AttachmentRef).kind === 'string',
      )
      .map((item) => ({ id: item.id, kind: item.kind }));
  } catch {
    return [];
  }
}

function formatMessageRow(row: MessageJoinRow): MessageDTO {
  const revoked = row.deleted_at !== null;
  return {
    id: row.id,
    room_id: row.room_id,
    seq: row.seq,
    sender_uid: row.sender_uid,
    sender_nickname: row.sender_nickname || String(row.sender_uid),
    sender_avatar_url: row.sender_avatar_url || '',
    client_msg_id: row.client_msg_id,
    reply_to_id: row.reply_to_id,
    text: revoked ? '' : row.text,
    attachments: revoked ? [] : parseAttachments(row.attachments_json),
    created_at: row.created_at,
    edited_at: row.edited_at,
    deleted_at: row.deleted_at,
    revoked,
  };
}

function normalizeAttachments(raw?: AttachmentRef[]): AttachmentRef[] {
  if (!Array.isArray(raw)) return [];
  const allowed = new Set(['image', 'voice', 'file', 'video']);
  const out: AttachmentRef[] = [];
  for (const item of raw) {
    if (!item || typeof item.id !== 'string' || !item.id.trim()) continue;
    const kind = allowed.has(item.kind) ? item.kind : 'file';
    out.push({ id: item.id.trim(), kind });
  }
  return out;
}

/**
 * v2.3 幂等写入消息：
 * - 强制 clientMsgId 非空
 * - 在 withWriteQueue + BEGIN IMMEDIATE 事务内检查双唯一约束、分配 seq、维护 media.ref_count + 1
 */
export async function appendMessage(
  db: DatabaseSync,
  input: NewMessageInput,
): Promise<{ seq: number; duplicated: boolean; message: MessageDTO }> {
  const clientMsgId = input.clientMsgId.trim();
  if (!clientMsgId) {
    throw new HttpError(400, 'client_msg_id 不能为空');
  }

  const text = input.text.trim();
  const attachments = normalizeAttachments(input.attachments);
  if (!text && attachments.length === 0) {
    throw new HttpError(400, '消息文本和附件不能同时为空');
  }

  return runWriteTx(db, () => {
    assertRoomMember(db, input.roomId, input.senderUid);

    // 幂等检查：同一条重发直接返回已存在的消息与 seq
    const dup = db
      .prepare(`
        SELECT m.*, u.nickname AS sender_nickname, u.avatar_url AS sender_avatar_url
        FROM messages m
        LEFT JOIN users u ON u.uid = m.sender_uid
        WHERE m.room_id = ? AND m.sender_uid = ? AND m.client_msg_id = ?
      `)
      .get(input.roomId, input.senderUid, clientMsgId) as MessageJoinRow | undefined;

    if (dup) {
      return {
        seq: dup.seq,
        duplicated: true,
        message: formatMessageRow(dup),
      };
    }

    const room = db.prepare('SELECT last_seq FROM rooms WHERE id = ?').get(input.roomId) as
      | { last_seq: number }
      | undefined;
    if (!room) {
      throw new HttpError(404, '会话不存在');
    }

    // 校验所有引用的 media 存在并增加引用计数
    if (attachments.length > 0) {
      const checkMedia = db.prepare('SELECT id FROM media WHERE id = ?');
      const incRef = db.prepare('UPDATE media SET ref_count = ref_count + 1 WHERE id = ?');
      for (const att of attachments) {
        const exists = checkMedia.get(att.id);
        if (!exists) {
          throw new HttpError(400, `引用的附件不存在：${att.id}`);
        }
        incRef.run(att.id);
      }
    }

    const seq = room.last_seq + 1;
    const now = Date.now();
    const id = input.id?.trim() || newId('msg');

    db.prepare(`
      INSERT INTO messages
        (id, room_id, seq, sender_uid, client_msg_id, reply_to_id, text, attachments_json, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      id,
      input.roomId,
      seq,
      input.senderUid,
      clientMsgId,
      input.replyToId ?? null,
      text,
      JSON.stringify(attachments),
      now,
    );

    db.prepare('UPDATE rooms SET last_seq = ?, updated_at = ? WHERE id = ?').run(
      seq,
      now,
      input.roomId,
    );

    // 发送者自动推进自己的已读游标
    db.prepare(`
      UPDATE room_members
      SET read_seq = MAX(read_seq, ?)
      WHERE room_id = ? AND uid = ?
    `).run(seq, input.roomId, input.senderUid);

    const inserted = db
      .prepare(`
        SELECT m.*, u.nickname AS sender_nickname, u.avatar_url AS sender_avatar_url
        FROM messages m
        LEFT JOIN users u ON u.uid = m.sender_uid
        WHERE m.id = ?
      `)
      .get(id) as MessageJoinRow;

    return {
      seq,
      duplicated: false,
      message: formatMessageRow(inserted),
    };
  });
}

/**
 * 增量拉取：按 seq > sinceSeq 升序返回（包含已撤回占位记录，确保客户端 seq 连续不出现空洞）。
 */
export function fetchSince(
  db: DatabaseSync,
  roomId: string,
  uid: number,
  sinceSeq: number,
  limit = 100,
): { items: MessageDTO[]; has_more: boolean } {
  assertRoomMember(db, roomId, uid);
  const safeSince = Number.isInteger(sinceSeq) && sinceSeq >= 0 ? sinceSeq : 0;
  const safeLimit = Math.min(Math.max(1, Number.isInteger(limit) ? limit : 100), 200);

  const rows = db
    .prepare(`
      SELECT m.*, u.nickname AS sender_nickname, u.avatar_url AS sender_avatar_url
      FROM messages m
      LEFT JOIN users u ON u.uid = m.sender_uid
      WHERE m.room_id = ? AND m.seq > ?
      ORDER BY m.seq ASC
      LIMIT ?
    `)
    .all(roomId, safeSince, safeLimit + 1) as unknown as MessageJoinRow[];

  const hasMore = rows.length > safeLimit;
  const slice = hasMore ? rows.slice(0, safeLimit) : rows;

  return {
    items: slice.map(formatMessageRow),
    has_more: hasMore,
  };
}

/**
 * 撤回消息：写 deleted_at 时间戳（不删行、不破坏 seq 连续性），并同步扣减 media.ref_count。
 */
export async function revokeMessage(
  db: DatabaseSync,
  roomId: string,
  actorUid: number,
  target: { msgId?: string; seq?: number },
): Promise<{ id: string; room_id: string; seq: number; deleted_at: number; revoked_by: number }> {
  const now = Date.now();

  return runWriteTx(db, () => {
    const member = assertRoomMember(db, roomId, actorUid);

    let row:
      | {
          id: string;
          room_id: string;
          seq: number;
          sender_uid: number;
          attachments_json: string;
          deleted_at: number | null;
        }
      | undefined;

    if (target.msgId) {
      row = db
        .prepare(
          'SELECT id, room_id, seq, sender_uid, attachments_json, deleted_at FROM messages WHERE room_id = ? AND id = ?',
        )
        .get(roomId, target.msgId) as typeof row;
    } else if (target.seq !== undefined && Number.isInteger(target.seq)) {
      row = db
        .prepare(
          'SELECT id, room_id, seq, sender_uid, attachments_json, deleted_at FROM messages WHERE room_id = ? AND seq = ?',
        )
        .get(roomId, target.seq) as typeof row;
    }

    if (!row) {
      throw new HttpError(404, '消息不存在');
    }

    const canRevoke =
      row.sender_uid === actorUid || member.role === 'owner' || member.role === 'admin';
    if (!canRevoke) {
      throw new HttpError(403, '只能撤回自己发送的消息');
    }

    if (row.deleted_at !== null) {
      return {
        id: row.id,
        room_id: row.room_id,
        seq: row.seq,
        deleted_at: row.deleted_at,
        revoked_by: actorUid,
      };
    }

    db.prepare('UPDATE messages SET deleted_at = ? WHERE id = ?').run(now, row.id);

    const attachments = parseAttachments(row.attachments_json);
    if (attachments.length > 0) {
      const decRef = db.prepare('UPDATE media SET ref_count = MAX(0, ref_count - 1) WHERE id = ?');
      for (const att of attachments) {
        decRef.run(att.id);
      }
    }

    return {
      id: row.id,
      room_id: row.room_id,
      seq: row.seq,
      deleted_at: now,
      revoked_by: actorUid,
    };
  });
}
