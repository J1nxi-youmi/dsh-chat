import type { DatabaseSync } from 'node:sqlite';

import { newId } from './crypto.js';
import { ADMIN_UID, BOT_DSH_UID, runWriteTx } from './db.js';
import { HttpError } from './http-utils.js';
import { ensureDmRoomSync, makeDmRoomId } from './rooms.js';

export function isBotAccount(user: { uid: number; role: string }): boolean {
  return user.role === 'bot' || user.uid >= BOT_DSH_UID;
}

export function isAdminCaller(uid: number, role: string): boolean {
  return uid === ADMIN_UID && role === 'admin';
}

export function hasAcceptedFriendship(db: DatabaseSync, uidA: number, uidB: number): boolean {
  const row = db
    .prepare(`
      SELECT 1
      FROM friendships
      WHERE status = 'accepted'
        AND ((requester_uid = ? AND addressee_uid = ?)
          OR (requester_uid = ? AND addressee_uid = ?))
      LIMIT 1
    `)
    .get(uidA, uidB, uidB, uidA);
  return Boolean(row);
}

export function searchUserByUid(
  db: DatabaseSync,
  currentUid: number,
  uidRaw: string,
  currentRole = 'member',
) {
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

  // 私有 Bot 权限闸门：仅管理员或已建立好友关系的账号可搜到 Bot
  if (isBotAccount(user) && !isAdminCaller(currentUid, currentRole) && friendshipStatus !== 'accepted') {
    return { user: null };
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
  requesterRole = 'member',
) {
  if (!Number.isInteger(targetUid) || targetUid <= 0) {
    throw new HttpError(400, '请提供有效的目标 UID');
  }
  if (requesterUid === targetUid) {
    throw new HttpError(400, '不能添加自己为好友');
  }

  const target = db.prepare('SELECT uid, role FROM users WHERE uid = ?').get(targetUid) as
    | { uid: number; role: string }
    | undefined;
  if (!target) {
    throw new HttpError(404, '目标用户不存在');
  }

  const targetIsBot = isBotAccount(target);
  if (targetIsBot && !isAdminCaller(requesterUid, requesterRole)) {
    throw new HttpError(403, '无权添加该私有机器人');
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

    // 管理员手动添加私有 Bot：直接写入 accepted 好友关系并建立私聊房间
    if (targetIsBot) {
      let id: string;
      if (existing) {
        id = existing.id;
        if (existing.status !== 'accepted') {
          db.prepare(`
            UPDATE friendships
            SET requester_uid = ?, addressee_uid = ?, status = 'accepted', note = ?, updated_at = ?
            WHERE id = ?
          `).run(requesterUid, targetUid, note, now, existing.id);
        }
      } else {
        id = newId('fr');
        db.prepare(`
          INSERT INTO friendships (id, requester_uid, addressee_uid, status, note, created_at, updated_at)
          VALUES (?, ?, ?, 'accepted', ?, ?, ?)
        `).run(id, requesterUid, targetUid, note, now, now);
      }
      const dm = ensureDmRoomSync(db, requesterUid, targetUid, now);
      return { ok: true, id, status: 'accepted', room_id: dm.roomId };
    }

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

export async function deleteFriend(
  db: DatabaseSync,
  currentUid: number,
  targetUid: number,
): Promise<{ ok: true; uid: number; deleted: boolean }> {
  if (!Number.isInteger(targetUid) || targetUid <= 0 || targetUid === currentUid) {
    throw new HttpError(400, '请提供有效的目标 UID');
  }

  const deleted = await runWriteTx(db, () => {
    const res = db
      .prepare(`
        DELETE FROM friendships
        WHERE (requester_uid = ? AND addressee_uid = ?)
           OR (requester_uid = ? AND addressee_uid = ?)
      `)
      .run(currentUid, targetUid, targetUid, currentUid);

    const dmId = makeDmRoomId(currentUid, targetUid);
    db.prepare('DELETE FROM room_members WHERE room_id = ? AND uid = ?').run(dmId, currentUid);
    const targetUser = db.prepare('SELECT uid, role FROM users WHERE uid = ?').get(targetUid) as
      | { uid: number; role: string }
      | undefined;
    // 若删除的是 Bot 或该私聊已无其他人类成员，直接清理空 DM 房间
    const remain = db
      .prepare('SELECT COUNT(*) AS cnt FROM room_members WHERE room_id = ?')
      .get(dmId) as { cnt: number };
    if (remain.cnt === 0 || (targetUser && isBotAccount(targetUser))) {
      db.prepare('DELETE FROM rooms WHERE id = ?').run(dmId);
    }
    return Number(res.changes) > 0;
  });

  return { ok: true, uid: targetUid, deleted };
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

export interface UnauthorizedBotRoomItem {
  room_id: string;
  bot_uid: number;
  human_uid: number;
  message_count: number;
}

export async function cleanupUnauthorizedBotRooms(
  db: DatabaseSync,
  options: { apply?: boolean; backfillAdminFriend?: boolean } = {},
): Promise<{
  dry_run: boolean;
  unauthorized_rooms: UnauthorizedBotRoomItem[];
  deleted_count: number;
  backfilled_admin_bots: number[];
}> {
  const apply = Boolean(options.apply);
  const backfillAdminFriend = Boolean(options.backfillAdminFriend);

  const rows = db
    .prepare(`
      SELECT r.id AS room_id,
             rm_bot.uid AS bot_uid,
             rm_human.uid AS human_uid,
             u_human.role AS human_role,
             (SELECT COUNT(*) FROM messages m WHERE m.room_id = r.id) AS message_count
      FROM rooms r
      JOIN room_members rm_bot ON rm_bot.room_id = r.id
      JOIN users u_bot ON u_bot.uid = rm_bot.uid AND (u_bot.role = 'bot' OR u_bot.uid >= 90001)
      JOIN room_members rm_human ON rm_human.room_id = r.id AND rm_human.uid != rm_bot.uid
      JOIN users u_human ON u_human.uid = rm_human.uid AND u_human.role != 'bot' AND u_human.uid < 90001
      WHERE r.type = 'dm'
      ORDER BY r.id ASC
    `)
    .all() as Array<{
    room_id: string;
    bot_uid: number;
    human_uid: number;
    human_role: string;
    message_count: number;
  }>;

  const unauthorizedRooms: UnauthorizedBotRoomItem[] = [];
  const adminBotsToBackfill: number[] = [];

  for (const row of rows) {
    const isAdmin = isAdminCaller(row.human_uid, row.human_role);
    const isFriend = hasAcceptedFriendship(db, row.human_uid, row.bot_uid);
    if (isAdmin) {
      if (backfillAdminFriend && !isFriend) {
        adminBotsToBackfill.push(row.bot_uid);
      }
      continue;
    }
    if (!isFriend) {
      unauthorizedRooms.push({
        room_id: row.room_id,
        bot_uid: row.bot_uid,
        human_uid: row.human_uid,
        message_count: row.message_count,
      });
    }
  }

  if (!apply) {
    return {
      dry_run: true,
      unauthorized_rooms: unauthorizedRooms,
      deleted_count: 0,
      backfilled_admin_bots: adminBotsToBackfill,
    };
  }

  const now = Date.now();
  const deletedCount = await runWriteTx(db, () => {
    let deleted = 0;
    const delRoom = db.prepare('DELETE FROM rooms WHERE id = ?');
    const delNonAcceptedFriendship = db.prepare(`
      DELETE FROM friendships
      WHERE status != 'accepted'
        AND ((requester_uid = ? AND addressee_uid = ?)
          OR (requester_uid = ? AND addressee_uid = ?))
    `);

    for (const item of unauthorizedRooms) {
      deleted += Number(delRoom.run(item.room_id).changes);
      delNonAcceptedFriendship.run(item.human_uid, item.bot_uid, item.bot_uid, item.human_uid);
    }

    for (const botUid of adminBotsToBackfill) {
      const existing = db
        .prepare(`
          SELECT id FROM friendships
          WHERE (requester_uid = ? AND addressee_uid = ?)
             OR (requester_uid = ? AND addressee_uid = ?)
          LIMIT 1
        `)
        .get(ADMIN_UID, botUid, botUid, ADMIN_UID) as { id: string } | undefined;

      if (existing) {
        db.prepare(`
          UPDATE friendships
          SET requester_uid = ?, addressee_uid = ?, status = 'accepted', updated_at = ?
          WHERE id = ?
        `).run(ADMIN_UID, botUid, now, existing.id);
      } else {
        db.prepare(`
          INSERT INTO friendships (id, requester_uid, addressee_uid, status, note, created_at, updated_at)
          VALUES (?, ?, ?, 'accepted', '', ?, ?)
        `).run(newId('fr'), ADMIN_UID, botUid, now, now);
      }
    }

    return deleted;
  });

  return {
    dry_run: false,
    unauthorized_rooms: unauthorizedRooms,
    deleted_count: deletedCount,
    backfilled_admin_bots: adminBotsToBackfill,
  };
}
