import type { DatabaseSync } from 'node:sqlite';

import { newId } from './crypto.js';
import { runWriteTx } from './db.js';
import { HttpError } from './http-utils.js';
import { ensureDmRoomSync } from './rooms.js';

export function searchUserByUid(db: DatabaseSync, currentUid: number, uidRaw: string) {
  const uid = Number(uidRaw.trim());
  if (!Number.isInteger(uid) || uid <= 0) {
    throw new HttpError(400, '请提供有效的数字 UID');
  }

  const user = db
    .prepare('SELECT uid, role, nickname, avatar_url, created_at FROM users WHERE uid = ?')
    .get(uid) as
    | { uid: number; role: string; nickname: string; avatar_url: string; created_at: number }
    | undefined;

  if (!user) {
    return { user: null };
  }

  let friendshipStatus: 'self' | 'accepted' | 'pending_sent' | 'pending_received' | 'none' = 'none';
  if (user.uid === currentUid) {
    friendshipStatus = 'self';
  } else {
    const rel = db
      .prepare(`
        SELECT requester_uid, addressee_uid, status
        FROM friendships
        WHERE (requester_uid = ? AND addressee_uid = ?)
           OR (requester_uid = ? AND addressee_uid = ?)
        ORDER BY updated_at DESC
        LIMIT 1
      `)
      .get(currentUid, user.uid, user.uid, currentUid) as
      | { requester_uid: number; addressee_uid: number; status: string }
      | undefined;

    if (rel?.status === 'accepted') {
      friendshipStatus = 'accepted';
    } else if (rel?.status === 'pending') {
      friendshipStatus = rel.requester_uid === currentUid ? 'pending_sent' : 'pending_received';
    }
  }

  return {
    user: {
      ...user,
      friendship_status: friendshipStatus,
    },
  };
}

export async function sendFriendRequest(
  db: DatabaseSync,
  requesterUid: number,
  targetUid: number,
  noteRaw = '',
) {
  if (!Number.isInteger(targetUid) || targetUid <= 0) {
    throw new HttpError(400, '请提供有效的目标 UID');
  }
  if (requesterUid === targetUid) {
    throw new HttpError(400, '不能添加自己为好友');
  }

  const target = db.prepare('SELECT uid FROM users WHERE uid = ?').get(targetUid);
  if (!target) {
    throw new HttpError(404, '目标用户不存在');
  }

  const note = noteRaw.trim().slice(0, 120);
  const now = Date.now();

  return runWriteTx(db, () => {
    const existing = db
      .prepare(`
        SELECT id, requester_uid, addressee_uid, status
        FROM friendships
        WHERE (requester_uid = ? AND addressee_uid = ?)
           OR (requester_uid = ? AND addressee_uid = ?)
        LIMIT 1
      `)
      .get(requesterUid, targetUid, targetUid, requesterUid) as
      | { id: string; requester_uid: number; addressee_uid: number; status: string }
      | undefined;

    if (existing) {
      if (existing.status === 'accepted') {
        const dm = ensureDmRoomSync(db, requesterUid, targetUid, now);
        return { ok: true, id: existing.id, status: 'accepted', room_id: dm.roomId };
      }
      if (existing.status === 'pending') {
        if (existing.requester_uid === targetUid) {
          // 对方已向我发起申请，直接互相同意并建私聊房间
          db.prepare('UPDATE friendships SET status = ?, updated_at = ? WHERE id = ?').run(
            'accepted',
            now,
            existing.id,
          );
          const dm = ensureDmRoomSync(db, requesterUid, targetUid, now);
          return { ok: true, id: existing.id, status: 'accepted', room_id: dm.roomId };
        }
        return { ok: true, id: existing.id, status: 'pending', room_id: null };
      }
      // 曾被拒绝：重新发起申请
      db.prepare(`
        UPDATE friendships
        SET requester_uid = ?, addressee_uid = ?, status = 'pending', note = ?, updated_at = ?
        WHERE id = ?
      `).run(requesterUid, targetUid, note, now, existing.id);
      return { ok: true, id: existing.id, status: 'pending', room_id: null };
    }

    const id = newId('fr');
    db.prepare(`
      INSERT INTO friendships (id, requester_uid, addressee_uid, status, note, created_at, updated_at)
      VALUES (?, ?, ?, 'pending', ?, ?, ?)
    `).run(id, requesterUid, targetUid, note, now, now);

    return { ok: true, id, status: 'pending', room_id: null };
  });
}

export async function acceptFriendRequest(
  db: DatabaseSync,
  currentUid: number,
  params: { requestId?: string; requesterUid?: number },
) {
  const now = Date.now();
  return runWriteTx(db, () => {
    let row:
      | { id: string; requester_uid: number; addressee_uid: number; status: string }
      | undefined;

    if (params.requestId) {
      row = db
        .prepare('SELECT id, requester_uid, addressee_uid, status FROM friendships WHERE id = ?')
        .get(params.requestId) as typeof row;
    } else if (params.requesterUid && Number.isInteger(params.requesterUid)) {
      row = db
        .prepare(`
          SELECT id, requester_uid, addressee_uid, status
          FROM friendships
          WHERE requester_uid = ? AND addressee_uid = ?
        `)
        .get(params.requesterUid, currentUid) as typeof row;
    }

    if (!row || row.addressee_uid !== currentUid) {
      throw new HttpError(404, '未找到待处理的好友申请');
    }
    if (row.status === 'accepted') {
      const dm = ensureDmRoomSync(db, row.requester_uid, currentUid, now);
      return { ok: true, id: row.id, status: 'accepted', room_id: dm.roomId };
    }
    if (row.status !== 'pending') {
      throw new HttpError(409, '该好友申请已处理');
    }

    db.prepare('UPDATE friendships SET status = ?, updated_at = ? WHERE id = ?').run(
      'accepted',
      now,
      row.id,
    );
    const dm = ensureDmRoomSync(db, row.requester_uid, currentUid, now);
    return { ok: true, id: row.id, status: 'accepted', room_id: dm.roomId };
  });
}

export async function rejectFriendRequest(
  db: DatabaseSync,
  currentUid: number,
  requestId: string,
) {
  const now = Date.now();
  return runWriteTx(db, () => {
    const row = db
      .prepare('SELECT id, addressee_uid, status FROM friendships WHERE id = ?')
      .get(requestId) as { id: string; addressee_uid: number; status: string } | undefined;

    if (!row || row.addressee_uid !== currentUid) {
      throw new HttpError(404, '未找到待处理的好友申请');
    }
    db.prepare('UPDATE friendships SET status = ?, updated_at = ? WHERE id = ?').run(
      'rejected',
      now,
      row.id,
    );
    return { ok: true, id: row.id, status: 'rejected' };
  });
}

export function listFriends(db: DatabaseSync, currentUid: number) {
  const accepted = db
    .prepare(`
      SELECT f.id, f.updated_at,
             u.uid, u.nickname, u.avatar_url, u.role
      FROM friendships f
      JOIN users u
        ON u.uid = CASE WHEN f.requester_uid = ? THEN f.addressee_uid ELSE f.requester_uid END
      WHERE f.status = 'accepted'
        AND (f.requester_uid = ? OR f.addressee_uid = ?)
      ORDER BY f.updated_at DESC
    `)
    .all(currentUid, currentUid, currentUid);

  const incoming = db
    .prepare(`
      SELECT f.id, f.note, f.created_at,
             u.uid AS requester_uid, u.nickname, u.avatar_url
      FROM friendships f
      JOIN users u ON u.uid = f.requester_uid
      WHERE f.addressee_uid = ? AND f.status = 'pending'
      ORDER BY f.created_at DESC
    `)
    .all(currentUid);

  const outgoing = db
    .prepare(`
      SELECT f.id, f.note, f.created_at,
             u.uid AS addressee_uid, u.nickname, u.avatar_url
      FROM friendships f
      JOIN users u ON u.uid = f.addressee_uid
      WHERE f.requester_uid = ? AND f.status = 'pending'
      ORDER BY f.created_at DESC
    `)
    .all(currentUid);

  return {
    friends: accepted,
    incoming_requests: incoming,
    outgoing_requests: outgoing,
  };
}
