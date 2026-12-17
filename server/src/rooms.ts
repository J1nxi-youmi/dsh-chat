import fs from 'node:fs';
import type http from 'node:http';
import path from 'node:path';
import type { DatabaseSync } from 'node:sqlite';

import { runWriteTx } from './db.js';
import { hasAcceptedFriendship, isAdminCaller, isBotAccount } from './friends.js';
import {
  detectImageType,
  extractFileUpload,
  HttpError,
  readRawBody,
} from './http-utils.js';

const MAX_GROUP_AVATAR_BYTES = 10 * 1024 * 1024;
const groupAvatarCacheByDir = new Map<string, Map<number, string>>();

function getGroupAvatarMap(avatarsDir: string): Map<number, string> {
  const key = path.resolve(avatarsDir);
  const cached = groupAvatarCacheByDir.get(key);
  if (cached) return cached;

  const map = new Map<number, string>();
  const bestTs = new Map<number, number>();
  try {
    if (fs.existsSync(avatarsDir)) {
      for (const name of fs.readdirSync(avatarsDir)) {
        const m = /^group_(\d+)_(\d+)\.[a-z0-9]+$/i.exec(name);
        if (!m) continue;
        const gid = Number(m[1]);
        const ts = Number(m[2]);
        if (!Number.isInteger(gid) || !Number.isFinite(ts)) continue;
        if (ts >= (bestTs.get(gid) ?? -1)) {
          bestTs.set(gid, ts);
          map.set(gid, `/api/avatars/${name}`);
        }
      }
    }
  } catch {
    // 目录不可读时降级为空头像
  }
  groupAvatarCacheByDir.set(key, map);
  return map;
}

export function resolveGroupAvatarUrl(gid: number, avatarsDir?: string): string {
  if (!avatarsDir) return '';
  return getGroupAvatarMap(avatarsDir).get(gid) ?? '';
}

function cleanupGroupAvatarFiles(gid: number, avatarsDir?: string, keepFilename?: string): void {
  if (!avatarsDir) return;
  try {
    if (fs.existsSync(avatarsDir)) {
      const prefix = `group_${gid}_`;
      for (const name of fs.readdirSync(avatarsDir)) {
        if (name.startsWith(prefix) && name !== keepFilename) {
          fs.rmSync(path.join(avatarsDir, name), { force: true });
        }
      }
    }
    if (!keepFilename) {
      getGroupAvatarMap(avatarsDir).delete(gid);
    }
  } catch {
    // 清理旧文件失败不影响主流程
  }
}

export function makeDmRoomId(u1: number, u2: number): string {
  const [a, b] = u1 < u2 ? [u1, u2] : [u2, u1];
  return `dm:${a}_${b}`;
}

/**
 * 同步函数：必须在 BEGIN IMMEDIATE 事务内调用。
 */
export function ensureDmRoomSync(
  db: DatabaseSync,
  u1: number,
  u2: number,
  now: number,
): { roomId: string; created: boolean } {
  if (u1 === u2) {
    throw new HttpError(400, '不能与自己创建私聊');
  }
  const roomId = makeDmRoomId(u1, u2);
  const existing = db.prepare('SELECT id FROM rooms WHERE id = ?').get(roomId) as
    | { id: string }
    | undefined;

  if (!existing) {
    db.prepare(`
      INSERT INTO rooms (id, type, title, last_seq, updated_at)
      VALUES (?, 'dm', '', 0, ?)
    `).run(roomId, now);
  }

  db.prepare(`
    INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
    VALUES (?, ?, 'member', 0, ?)
  `).run(roomId, u1, now);
  db.prepare(`
    INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
    VALUES (?, ?, 'member', 0, ?)
  `).run(roomId, u2, now);

  return { roomId, created: !existing };
}

export async function createDmRoom(
  db: DatabaseSync,
  uid: number,
  targetUid: number,
  requesterRole = 'member',
): Promise<{ id: string; type: 'dm'; created: boolean }> {
  if (!Number.isInteger(targetUid) || targetUid <= 0) {
    throw new HttpError(400, '无效的目标 UID');
  }
  const target = db.prepare('SELECT uid, role FROM users WHERE uid = ?').get(targetUid) as
    | { uid: number; role: string }
    | undefined;
  if (!target) {
    throw new HttpError(404, '目标用户不存在');
  }

  if (
    isBotAccount(target) &&
    !isAdminCaller(uid, requesterRole) &&
    !hasAcceptedFriendship(db, uid, targetUid)
  ) {
    throw new HttpError(403, '无权与该私有机器人建立会话');
  }

  const now = Date.now();
  const res = await runWriteTx(db, () => ensureDmRoomSync(db, uid, targetUid, now));
  return { id: res.roomId, type: 'dm', created: res.created };
}

export async function createGroupRoom(
  db: DatabaseSync,
  ownerUid: number,
  titleRaw: string,
  memberUidsRaw: unknown[],
  ownerRole = 'member',
): Promise<{ id: string; gid: number; type: 'group'; title: string; member_uids: number[] }> {
  const title = titleRaw.trim();
  if (!title || title.length > 64) {
    throw new HttpError(400, '群名称不能为空且长度不能超过 64 个字符');
  }

  const uniqueMembers = new Set<number>([ownerUid]);
  for (const raw of memberUidsRaw) {
    const n = Number(raw);
    if (Number.isInteger(n) && n > 0) uniqueMembers.add(n);
  }

  const now = Date.now();
  return runWriteTx(db, () => {
    const validMembers: number[] = [];
    for (const memberUid of uniqueMembers) {
      const target = db.prepare('SELECT uid, role FROM users WHERE uid = ?').get(memberUid) as
        | { uid: number; role: string }
        | undefined;
      if (!target) continue;
      if (
        memberUid !== ownerUid &&
        isBotAccount(target) &&
        !isAdminCaller(ownerUid, ownerRole) &&
        !hasAcceptedFriendship(db, ownerUid, memberUid)
      ) {
        throw new HttpError(403, '无权邀请未授权的私有机器人入群');
      }
      validMembers.push(memberUid);
    }

    const insertGroup = db
      .prepare('INSERT INTO groups (title, owner_uid, created_at) VALUES (?, ?, ?)')
      .run(title, ownerUid, now);
    const gid = Number(insertGroup.lastInsertRowid);
    const roomId = `group:${gid}`;

    db.prepare(`
      INSERT INTO rooms (id, type, title, last_seq, updated_at)
      VALUES (?, 'group', ?, 0, ?)
    `).run(roomId, title, now);

    const insertMember = db.prepare(`
      INSERT INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, ?, 0, ?)
    `);
    for (const memberUid of validMembers) {
      insertMember.run(roomId, memberUid, memberUid === ownerUid ? 'owner' : 'member', now);
    }

    return {
      id: roomId,
      gid,
      type: 'group' as const,
      title,
      member_uids: validMembers,
    };
  });
}

export function getRoomMemberUids(db: DatabaseSync, roomId: string): number[] {
  const rows = db
    .prepare('SELECT uid FROM room_members WHERE room_id = ?')
    .all(roomId) as Array<{ uid: number }>;
  return rows.map((r) => r.uid);
}

export function assertRoomMember(db: DatabaseSync, roomId: string, uid: number): { role: string } {
  const row = db
    .prepare('SELECT role FROM room_members WHERE room_id = ? AND uid = ?')
    .get(roomId, uid) as { role: string } | undefined;
  if (!row) {
    throw new HttpError(403, '你不是该会话的成员');
  }
  return row;
}

function formatAttachmentsPreview(rawJson: string): string {
  try {
    const parsed = JSON.parse(rawJson);
    if (!Array.isArray(parsed) || parsed.length === 0) return '[附件]';
    const first = parsed[0] as { kind?: unknown; name?: unknown } | null;
    const kind = String(first?.kind ?? '').toLowerCase();
    const name = String(first?.name ?? '').trim();
    if (kind === 'image') return '[图片]';
    if (kind === 'voice') return '[语音]';
    if (kind === 'file') return name ? `[文件] ${name}` : '[文件]';
  } catch {
    // 异常 JSON 退回默认文案
  }
  return '[附件]';
}

export function listUserRooms(db: DatabaseSync, uid: number, avatarsDir?: string) {
  const rows = db
    .prepare(`
      SELECT r.id, r.type, r.title, r.last_seq, r.updated_at,
             rm.role AS my_role, rm.read_seq,
             m.text AS last_text, m.deleted_at AS last_deleted_at,
             m.attachments_json AS last_attachments_json
      FROM room_members rm
      JOIN rooms r ON r.id = rm.room_id
      LEFT JOIN messages m
        ON m.room_id = r.id AND m.seq = r.last_seq
      WHERE rm.uid = ?
      ORDER BY r.updated_at DESC
    `)
    .all(uid) as Array<{
    id: string;
    type: string;
    title: string;
    last_seq: number;
    updated_at: number;
    my_role: string;
    read_seq: number;
    last_text: string | null;
    last_deleted_at: number | null;
    last_attachments_json: string | null;
  }>;

  const peerStmt = db.prepare(`
    SELECT u.uid, u.nickname, u.avatar_url
    FROM room_members rm
    JOIN users u ON u.uid = rm.uid
    WHERE rm.room_id = ? AND rm.uid != ?
    LIMIT 1
  `);

  return {
    items: rows.map((row) => {
      let title = row.title;
      let avatarUrl = '';
      let peerUid: number | null = null;

      if (row.type === 'dm') {
        const peer = peerStmt.get(row.id, uid) as
          | { uid: number; nickname: string; avatar_url: string }
          | undefined;
        if (peer) {
          peerUid = peer.uid;
          title = peer.nickname || String(peer.uid);
          avatarUrl = peer.avatar_url || '';
        }
      } else if (row.type === 'group') {
        const gid = parseGroupGid(row.id);
        if (gid !== null) {
          avatarUrl = resolveGroupAvatarUrl(gid, avatarsDir);
        }
      }

      let lastPreview = '';
      if (row.last_seq > 0) {
        if (row.last_deleted_at !== null) {
          lastPreview = '撤回了一条消息';
        } else if (row.last_text && row.last_text.trim()) {
          lastPreview = row.last_text;
        } else if (row.last_attachments_json && row.last_attachments_json !== '[]') {
          lastPreview = formatAttachmentsPreview(row.last_attachments_json);
        }
      }

      return {
        id: row.id,
        type: row.type,
        title: title || row.id,
        avatar_url: avatarUrl,
        peer_uid: peerUid,
        my_role: row.my_role,
        last_seq: row.last_seq,
        read_seq: row.read_seq,
        unread_count: Math.max(0, row.last_seq - row.read_seq),
        last_message: lastPreview,
        updated_at: row.updated_at,
      };
    }),
  };
}

export async function markRoomRead(
  db: DatabaseSync,
  roomId: string,
  uid: number,
  readSeqInput: number,
): Promise<{ room_id: string; uid: number; read_seq: number }> {
  if (!Number.isInteger(readSeqInput) || readSeqInput < 0) {
    throw new HttpError(400, 'read_seq 必须为非负整数');
  }

  return runWriteTx(db, () => {
    assertRoomMember(db, roomId, uid);
    const room = db.prepare('SELECT last_seq FROM rooms WHERE id = ?').get(roomId) as
      | { last_seq: number }
      | undefined;
    if (!room) {
      throw new HttpError(404, '会话不存在');
    }

    const clamped = Math.min(readSeqInput, room.last_seq);
    db.prepare(`
      UPDATE room_members
      SET read_seq = MAX(read_seq, ?)
      WHERE room_id = ? AND uid = ?
    `).run(clamped, roomId, uid);

    const updated = db
      .prepare('SELECT read_seq FROM room_members WHERE room_id = ? AND uid = ?')
      .get(roomId, uid) as { read_seq: number };

    return {
      room_id: roomId,
      uid,
      read_seq: updated.read_seq,
    };
  });
}

export interface RoomMemberInfo {
  uid: number;
  nickname: string;
  avatar_url: string;
  user_role: string;
  role: string;
  joined_at: number;
}

export function listRoomMembers(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
): { room_id: string; type: string; title: string; items: RoomMemberInfo[] } {
  assertRoomMember(db, roomId, requesterUid);
  const room = db.prepare('SELECT id, type, title FROM rooms WHERE id = ?').get(roomId) as
    | { id: string; type: string; title: string }
    | undefined;
  if (!room) {
    throw new HttpError(404, '会话不存在');
  }

  const rows = db
    .prepare(`
      SELECT rm.uid, rm.role, rm.joined_at,
             u.nickname, u.avatar_url, u.role AS user_role
      FROM room_members rm
      JOIN users u ON u.uid = rm.uid
      WHERE rm.room_id = ?
      ORDER BY
        CASE rm.role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 ELSE 2 END ASC,
        rm.joined_at ASC
    `)
    .all(roomId) as RoomMemberInfo[];

  return {
    room_id: room.id,
    type: room.type,
    title: room.title,
    items: rows,
  };
}

export async function addGroupMembers(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  memberUidsRaw: unknown[],
  requesterRole = 'member',
): Promise<{ ok: true; room_id: string; added_uids: number[]; items: RoomMemberInfo[] }> {
  const uniqueUids = new Set<number>();
  for (const raw of memberUidsRaw) {
    const n = Number(raw);
    if (Number.isInteger(n) && n > 0) uniqueUids.add(n);
  }
  if (uniqueUids.size === 0) {
    throw new HttpError(400, '请至少提供一个有效的成员 UID');
  }

  const now = Date.now();
  const addedUids = await runWriteTx(db, () => {
    assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room) {
      throw new HttpError(404, '群聊不存在');
    }
    if (room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持添加成员');
    }

    const added: number[] = [];
    const checkUser = db.prepare('SELECT uid, role FROM users WHERE uid = ?');
    const insertMember = db.prepare(`
      INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, 'member', 0, ?)
    `);

    for (const targetUid of uniqueUids) {
      const target = checkUser.get(targetUid) as { uid: number; role: string } | undefined;
      if (!target) continue;
      if (
        isBotAccount(target) &&
        !isAdminCaller(requesterUid, requesterRole) &&
        !hasAcceptedFriendship(db, requesterUid, targetUid)
      ) {
        throw new HttpError(403, '无权邀请未授权的私有机器人入群');
      }
      const res = insertMember.run(roomId, targetUid, now);
      if (res.changes > 0) {
        added.push(targetUid);
      }
    }

    if (added.length > 0) {
      db.prepare('UPDATE rooms SET updated_at = ? WHERE id = ?').run(now, roomId);
    }

    return added;
  });

  const members = listRoomMembers(db, roomId, requesterUid);
  return {
    ok: true,
    room_id: roomId,
    added_uids: addedUids,
    items: members.items,
  };
}

function parseGroupGid(roomId: string): number | null {
  const m = roomId.match(/^group:(\d+)$/);
  if (!m) return null;
  const gid = Number(m[1]);
  return Number.isInteger(gid) && gid > 0 ? gid : null;
}

export async function updateGroupRoom(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  titleRaw: string,
): Promise<{ ok: true; id: string; title: string }> {
  const title = titleRaw.trim();
  if (!title || title.length > 64) {
    throw new HttpError(400, '群名称不能为空且长度不能超过 64 个字符');
  }

  const now = Date.now();
  return runWriteTx(db, () => {
    const myMember = assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room || room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持修改群名称');
    }
    if (myMember.role !== 'owner' && myMember.role !== 'admin') {
      throw new HttpError(403, '仅群主或管理员可以修改群名称');
    }

    db.prepare('UPDATE rooms SET title = ?, updated_at = ? WHERE id = ?').run(title, now, roomId);
    const gid = parseGroupGid(roomId);
    if (gid !== null) {
      db.prepare('UPDATE groups SET title = ? WHERE gid = ?').run(title, gid);
    }

    return { ok: true, id: roomId, title };
  });
}

export async function uploadGroupAvatar(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  req: http.IncomingMessage,
  avatarsDir: string,
): Promise<{ ok: true; id: string; avatar_url: string }> {
  const myMember = assertRoomMember(db, roomId, requesterUid);
  const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
    | { id: string; type: string }
    | undefined;
  if (!room || room.type !== 'group') {
    throw new HttpError(400, '仅群聊支持更换群头像');
  }
  if (myMember.role !== 'owner' && myMember.role !== 'admin') {
    throw new HttpError(403, '仅群主或管理员可以更换群头像');
  }
  const gid = parseGroupGid(roomId);
  if (gid === null) {
    throw new HttpError(400, '无效的群聊 ID');
  }

  const rawBody = await readRawBody(req, MAX_GROUP_AVATAR_BYTES + 128 * 1024);
  const extracted = extractFileUpload(
    rawBody,
    String(req.headers['content-type'] || ''),
    `group_${gid}.png`,
  );
  if (extracted.bytes.length === 0) {
    throw new HttpError(400, '头像文件内容为空');
  }
  if (extracted.bytes.length > MAX_GROUP_AVATAR_BYTES) {
    throw new HttpError(413, '群头像大小不能超过 10MB');
  }
  const detected = detectImageType(extracted.bytes);
  if (!detected) {
    throw new HttpError(400, '群头像仅支持 jpg、png、webp 格式');
  }

  fs.mkdirSync(avatarsDir, { recursive: true });
  const filename = `group_${gid}_${Date.now()}.${detected.ext}`;
  fs.writeFileSync(path.join(avatarsDir, filename), extracted.bytes);
  const avatarUrl = `/api/avatars/${filename}`;
  getGroupAvatarMap(avatarsDir).set(gid, avatarUrl);
  cleanupGroupAvatarFiles(gid, avatarsDir, filename);

  await runWriteTx(db, () => {
    db.prepare('UPDATE rooms SET updated_at = ? WHERE id = ?').run(Date.now(), roomId);
  });

  return { ok: true, id: roomId, avatar_url: avatarUrl };
}

export async function dissolveGroupRoom(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  avatarsDir?: string,
): Promise<{ ok: true; id: string; dissolved: true }> {
  const result = await runWriteTx(db, () => {
    const myMember = assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room || room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持解散');
    }
    if (myMember.role !== 'owner') {
      throw new HttpError(403, '仅群主可以解散群聊');
    }

    db.prepare('DELETE FROM rooms WHERE id = ?').run(roomId);
    const gid = parseGroupGid(roomId);
    if (gid !== null) {
      db.prepare('DELETE FROM groups WHERE gid = ?').run(gid);
    }
    return { ok: true as const, id: roomId, dissolved: true as const, gid };
  });
  if (result.gid !== null) {
    cleanupGroupAvatarFiles(result.gid, avatarsDir);
  }
  return { ok: true, id: result.id, dissolved: true };
}

export async function transferGroupOwner(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  targetUid: number,
): Promise<{ ok: true; room_id: string; new_owner_uid: number }> {
  if (!Number.isInteger(targetUid) || targetUid <= 0 || targetUid === requesterUid) {
    throw new HttpError(400, '请选择有效的目标群成员');
  }

  const now = Date.now();
  return runWriteTx(db, () => {
    const myMember = assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room || room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持转让群主');
    }
    if (myMember.role !== 'owner') {
      throw new HttpError(403, '仅群主可以转让群主身份');
    }

    const targetMember = db
      .prepare('SELECT uid FROM room_members WHERE room_id = ? AND uid = ?')
      .get(roomId, targetUid);
    if (!targetMember) {
      throw new HttpError(404, '目标用户不在该群聊中');
    }

    db.prepare("UPDATE room_members SET role = 'member' WHERE room_id = ? AND uid = ?").run(
      roomId,
      requesterUid,
    );
    db.prepare("UPDATE room_members SET role = 'owner' WHERE room_id = ? AND uid = ?").run(
      roomId,
      targetUid,
    );
    const gid = parseGroupGid(roomId);
    if (gid !== null) {
      db.prepare('UPDATE groups SET owner_uid = ? WHERE gid = ?').run(targetUid, gid);
    }
    db.prepare('UPDATE rooms SET updated_at = ? WHERE id = ?').run(now, roomId);

    return { ok: true, room_id: roomId, new_owner_uid: targetUid };
  });
}

export async function updateGroupMemberRole(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  targetUid: number,
  roleRaw: string,
): Promise<{ ok: true; room_id: string; uid: number; role: 'admin' | 'member' }> {
  const role = roleRaw === 'admin' ? 'admin' : roleRaw === 'member' ? 'member' : null;
  if (!role) {
    throw new HttpError(400, '成员角色仅支持 admin 或 member');
  }
  if (!Number.isInteger(targetUid) || targetUid <= 0 || targetUid === requesterUid) {
    throw new HttpError(400, '无效的目标成员 UID');
  }

  return runWriteTx(db, () => {
    const myMember = assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room || room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持设置管理员');
    }
    if (myMember.role !== 'owner') {
      throw new HttpError(403, '仅群主可以设置或取消管理员');
    }

    const targetMember = db
      .prepare('SELECT role FROM room_members WHERE room_id = ? AND uid = ?')
      .get(roomId, targetUid) as { role: string } | undefined;
    if (!targetMember) {
      throw new HttpError(404, '该用户不在群聊中');
    }
    if (targetMember.role === 'owner') {
      throw new HttpError(400, '不能修改群主角色');
    }

    db.prepare('UPDATE room_members SET role = ? WHERE room_id = ? AND uid = ?').run(
      role,
      roomId,
      targetUid,
    );

    return { ok: true, room_id: roomId, uid: targetUid, role };
  });
}

export async function removeGroupMember(
  db: DatabaseSync,
  roomId: string,
  requesterUid: number,
  targetUid: number,
  avatarsDir?: string,
): Promise<{
  ok: true;
  room_id: string;
  removed_uid: number;
  dissolved?: boolean;
  new_owner_uid?: number | null;
}> {
  if (!Number.isInteger(targetUid) || targetUid <= 0) {
    throw new HttpError(400, '无效的成员 UID');
  }

  return runWriteTx(db, () => {
    const myMember = assertRoomMember(db, roomId, requesterUid);
    const room = db.prepare('SELECT id, type FROM rooms WHERE id = ?').get(roomId) as
      | { id: string; type: string }
      | undefined;
    if (!room || room.type !== 'group') {
      throw new HttpError(400, '仅群聊支持移除或退出成员');
    }

    const targetMember = db
      .prepare('SELECT role FROM room_members WHERE room_id = ? AND uid = ?')
      .get(roomId, targetUid) as { role: string } | undefined;
    if (!targetMember) {
      throw new HttpError(404, '该用户不在群聊中');
    }

    if (targetMember.role === 'owner') {
      // 其他人不能踢群主；但群主本人退出时自动顺延转让给管理员/最早成员，若只剩一人则自动解散。
      if (targetUid !== requesterUid) {
        throw new HttpError(400, '群主不可被移除');
      }
      const nextOwner = db
        .prepare(`
          SELECT uid
          FROM room_members
          WHERE room_id = ? AND uid != ?
          ORDER BY CASE role WHEN 'admin' THEN 0 ELSE 1 END ASC, joined_at ASC
          LIMIT 1
        `)
        .get(roomId, targetUid) as { uid: number } | undefined;

      const gid = parseGroupGid(roomId);
      if (!nextOwner) {
        db.prepare('DELETE FROM rooms WHERE id = ?').run(roomId);
        if (gid !== null) {
          db.prepare('DELETE FROM groups WHERE gid = ?').run(gid);
          cleanupGroupAvatarFiles(gid, avatarsDir);
        }
        return {
          ok: true,
          room_id: roomId,
          removed_uid: targetUid,
          dissolved: true,
          new_owner_uid: null,
        };
      }

      db.prepare("UPDATE room_members SET role = 'owner' WHERE room_id = ? AND uid = ?").run(
        roomId,
        nextOwner.uid,
      );
      if (gid !== null) {
        db.prepare('UPDATE groups SET owner_uid = ? WHERE gid = ?').run(nextOwner.uid, gid);
      }
      db.prepare('DELETE FROM room_members WHERE room_id = ? AND uid = ?').run(roomId, targetUid);
      return {
        ok: true,
        room_id: roomId,
        removed_uid: targetUid,
        dissolved: false,
        new_owner_uid: nextOwner.uid,
      };
    }

    if (targetUid !== requesterUid && myMember.role !== 'owner' && myMember.role !== 'admin') {
      throw new HttpError(403, '仅群主或管理员可以移除其他成员');
    }

    // 管理员不能移除其他管理员，仅群主可移除管理员
    if (targetUid !== requesterUid && targetMember.role === 'admin' && myMember.role !== 'owner') {
      throw new HttpError(403, '仅群主可以移除群管理员');
    }

    db.prepare('DELETE FROM room_members WHERE room_id = ? AND uid = ?').run(roomId, targetUid);
    return {
      ok: true,
      room_id: roomId,
      removed_uid: targetUid,
    };
  });
}
