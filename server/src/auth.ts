import fs from 'node:fs';
import path from 'node:path';
import type http from 'node:http';
import type { DatabaseSync } from 'node:sqlite';

import {
  generateInviteCode,
  hashPassword,
  hashToken,
  issueDeviceToken,
  newId,
  verifyPassword,
} from './crypto.js';
import {
  ADMIN_UID,
  allocateHumanUid,
  BOT_DSH_UID,
  runWriteTx,
  withWriteQueue,
} from './db.js';
import {
  detectImageType,
  extractFileUpload,
  HttpError,
  readJsonBody,
  readRawBody,
} from './http-utils.js';

const MAX_AVATAR_BYTES = 2 * 1024 * 1024; // 2MB

export interface AuthContext {
  uid: number;
  role: string;
  nickname: string;
  avatarUrl: string;
  deviceId: string;
}

export interface PublicUser {
  uid: number;
  role: string;
  nickname: string;
  avatar_url: string;
  created_at: number;
}

interface UserRow {
  uid: number;
  role: string;
  nickname: string;
  avatar_url: string;
  password_hash: string;
  created_at: number;
}

export function formatPublicUser(row: Pick<UserRow, 'uid' | 'role' | 'nickname' | 'avatar_url' | 'created_at'>): PublicUser {
  return {
    uid: row.uid,
    role: row.role,
    nickname: row.nickname,
    avatar_url: row.avatar_url || '',
    created_at: row.created_at,
  };
}

export function authenticateToken(db: DatabaseSync, rawToken: string): AuthContext | null {
  const trimmed = rawToken.trim();
  if (!trimmed) return null;
  const tokenHash = hashToken(trimmed);
  const row = db
    .prepare(`
      SELECT u.uid, u.role, u.nickname, u.avatar_url, d.id AS device_id
      FROM devices d
      JOIN users u ON u.uid = d.uid
      WHERE d.token_hash = ?
    `)
    .get(tokenHash) as
    | {
        uid: number;
        role: string;
        nickname: string;
        avatar_url: string;
        device_id: string;
      }
    | undefined;

  if (!row) return null;

  // 轻量异步刷新设备活跃时间（经串行队列）
  const now = Date.now();
  void withWriteQueue(() => {
    db.prepare('UPDATE devices SET last_seen_at = ? WHERE id = ?').run(now, row.device_id);
  }).catch(() => {});

  return {
    uid: row.uid,
    role: row.role,
    nickname: row.nickname,
    avatarUrl: row.avatar_url || '',
    deviceId: row.device_id,
  };
}

export function authenticateRequest(
  db: DatabaseSync,
  req: http.IncomingMessage,
  url?: URL,
): AuthContext {
  let rawToken = '';
  const authHeader = (req.headers.authorization || '').toString();
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (match) {
    rawToken = match[1].trim();
  } else if (url) {
    rawToken = (url.searchParams.get('token') || '').trim();
  }

  const ctx = authenticateToken(db, rawToken);
  if (!ctx) {
    throw new HttpError(401, '未登录或设备凭证已失效，请重新登录');
  }
  return ctx;
}

/**
 * v2.3 管理员鉴权：同时校验 uid === 10001 && role === 'admin'，否则返回 404（隐藏接口存在性）。
 */
export function requireAdmin(auth: AuthContext): void {
  if (auth.uid !== ADMIN_UID || auth.role !== 'admin') {
    throw new HttpError(404, 'Not Found');
  }
}

export async function handleRegister(
  db: DatabaseSync,
  req: http.IncomingMessage,
  registerMode: 'invite' | 'open' | 'closed',
): Promise<{
  ok: true;
  uid: number;
  token: string;
  device_id: string;
  user: PublicUser;
}> {
  if (registerMode === 'closed') {
    throw new HttpError(403, '服务器已关闭注册');
  }

  const body = await readJsonBody(req);
  const nickname = String(body.nickname ?? '').trim();
  const password = String(body.password ?? '');
  const inviteCode = String(body.invite_code ?? '').trim().toUpperCase();
  const platform = normalizePlatform(String(body.platform ?? 'win'));
  const deviceName = String(body.device_name ?? 'Qingyu Client').trim().slice(0, 64) || 'Qingyu Client';

  if (!nickname || nickname.length > 32) {
    throw new HttpError(400, '昵称不能为空且长度不能超过 32 个字符');
  }
  if (password.length < 6) {
    throw new HttpError(400, '密码长度至少为 6 位');
  }
  if (registerMode === 'invite' && !inviteCode) {
    throw new HttpError(400, '当前服务器需要有效邀请码才能注册');
  }

  const passwordHash = hashPassword(password);
  const { raw: rawToken, hash: tokenHash } = issueDeviceToken();
  const deviceId = newId('dev');
  const now = Date.now();

  const created = await runWriteTx(db, () => {
    if (registerMode === 'invite') {
      const codeRow = db
        .prepare('SELECT code, used_by, expires_at FROM invite_codes WHERE code = ?')
        .get(inviteCode) as { code: string; used_by: number | null; expires_at: number } | undefined;

      if (!codeRow || codeRow.used_by !== null || codeRow.expires_at <= now) {
        throw new HttpError(403, '邀请码无效、已被使用或已过期');
      }
    }

    const uid = allocateHumanUid(db);

    db.prepare(`
      INSERT INTO users (uid, role, nickname, avatar_url, password_hash, created_at)
      VALUES (?, 'member', ?, '', ?, ?)
    `).run(uid, nickname, passwordHash, now);

    if (registerMode === 'invite') {
      db.prepare('UPDATE invite_codes SET used_by = ? WHERE code = ?').run(uid, inviteCode);
    }

    db.prepare(`
      INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
      VALUES (?, ?, ?, ?, ?, '', '', ?)
    `).run(deviceId, uid, platform, deviceName, tokenHash, now);

    // 自动建立与 DSH Bot 90001 的私聊会话
    const dmId = `dm:${uid}_${BOT_DSH_UID}`;
    db.prepare(`
      INSERT OR IGNORE INTO rooms (id, type, title, last_seq, updated_at)
      VALUES (?, 'dm', '', 0, ?)
    `).run(dmId, now);
    db.prepare(`
      INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, 'member', 0, ?)
    `).run(dmId, uid, now);
    db.prepare(`
      INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, 'member', 0, ?)
    `).run(dmId, BOT_DSH_UID, now);

    return {
      uid,
      role: 'member',
      nickname,
      avatar_url: '',
      created_at: now,
    };
  });

  return {
    ok: true,
    uid: created.uid,
    token: rawToken,
    device_id: deviceId,
    user: created,
  };
}

export async function handleLogin(
  db: DatabaseSync,
  req: http.IncomingMessage,
): Promise<{
  ok: true;
  uid: number;
  token: string;
  device_id: string;
  user: PublicUser;
}> {
  const body = await readJsonBody(req);
  const uid = Number(String(body.uid ?? '').trim());
  const password = String(body.password ?? '');
  const platform = normalizePlatform(String(body.platform ?? 'win'));
  const deviceName = String(body.device_name ?? 'Qingyu Client').trim().slice(0, 64) || 'Qingyu Client';

  if (!Number.isInteger(uid) || uid <= 0 || !password) {
    throw new HttpError(400, '请提供有效的数字 UID 和密码');
  }

  const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(uid) as UserRow | undefined;
  if (!user || user.role === 'bot' || !verifyPassword(password, user.password_hash)) {
    throw new HttpError(401, 'UID 或密码错误');
  }

  const { raw: rawToken, hash: tokenHash } = issueDeviceToken();
  const deviceId = newId('dev');
  const now = Date.now();

  await runWriteTx(db, () => {
    db.prepare(`
      INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
      VALUES (?, ?, ?, ?, ?, '', '', ?)
    `).run(deviceId, user.uid, platform, deviceName, tokenHash, now);
  });

  return {
    ok: true,
    uid: user.uid,
    token: rawToken,
    device_id: deviceId,
    user: formatPublicUser(user),
  };
}

export async function handleLogout(db: DatabaseSync, auth: AuthContext): Promise<{ ok: true }> {
  await runWriteTx(db, () => {
    db.prepare('DELETE FROM devices WHERE id = ? AND uid = ?').run(auth.deviceId, auth.uid);
  });
  return { ok: true };
}

export async function handleChangePassword(
  db: DatabaseSync,
  auth: AuthContext,
  req: http.IncomingMessage,
): Promise<{ ok: true; message: string }> {
  const body = await readJsonBody(req);
  const oldPassword = String(body.old_password ?? '');
  const newPassword = String(body.new_password ?? '');

  if (!oldPassword || !newPassword) {
    throw new HttpError(400, '请提供原密码和新密码');
  }
  if (newPassword.length < 6) {
    throw new HttpError(400, '新密码长度至少为 6 位');
  }
  if (oldPassword === newPassword) {
    throw new HttpError(400, '新密码不能与原密码相同');
  }

  const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid) as UserRow | undefined;
  if (!user || !verifyPassword(oldPassword, user.password_hash)) {
    throw new HttpError(400, '原密码不正确');
  }

  const newHash = hashPassword(newPassword);
  await runWriteTx(db, () => {
    db.prepare('UPDATE users SET password_hash = ? WHERE uid = ?').run(newHash, auth.uid);
    // 改密后失效该账号名下所有旧设备 token
    db.prepare('DELETE FROM devices WHERE uid = ?').run(auth.uid);
  });

  return { ok: true, message: '密码已修改，请重新登录' };
}

export function handleGetMe(db: DatabaseSync, auth: AuthContext): PublicUser {
  const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid) as UserRow | undefined;
  if (!user) {
    throw new HttpError(404, '用户不存在');
  }
  return formatPublicUser(user);
}

export async function handleUpdateProfile(
  db: DatabaseSync,
  auth: AuthContext,
  req: http.IncomingMessage,
): Promise<PublicUser> {
  const body = await readJsonBody(req);
  const nickname = String(body.nickname ?? '').trim();
  if (!nickname || nickname.length > 32) {
    throw new HttpError(400, '昵称不能为空且长度不能超过 32 个字符');
  }

  await runWriteTx(db, () => {
    db.prepare('UPDATE users SET nickname = ? WHERE uid = ?').run(nickname, auth.uid);
  });

  return handleGetMe(db, auth);
}

export async function handleUploadAvatar(
  db: DatabaseSync,
  auth: AuthContext,
  req: http.IncomingMessage,
  avatarsDir: string,
): Promise<PublicUser> {
  const rawBody = await readRawBody(req, MAX_AVATAR_BYTES + 64 * 1024);
  const extracted = extractFileUpload(rawBody, String(req.headers['content-type'] || ''), 'avatar');
  if (extracted.bytes.length === 0) {
    throw new HttpError(400, '头像文件内容为空');
  }
  if (extracted.bytes.length > MAX_AVATAR_BYTES) {
    throw new HttpError(413, '头像图片不能超过 2MB');
  }

  const detected = detectImageType(extracted.bytes);
  if (!detected) {
    throw new HttpError(400, '仅支持 jpg、png、webp 格式的图片');
  }

  const filename = `${auth.uid}_${Date.now()}.${detected.ext}`;
  const diskPath = path.join(avatarsDir, filename);
  fs.writeFileSync(diskPath, extracted.bytes);

  const oldUser = db.prepare('SELECT avatar_url FROM users WHERE uid = ?').get(auth.uid) as
    | { avatar_url: string }
    | undefined;
  const avatarUrl = `/api/avatars/${filename}`;

  await runWriteTx(db, () => {
    db.prepare('UPDATE users SET avatar_url = ? WHERE uid = ?').run(avatarUrl, auth.uid);
  });

  if (oldUser?.avatar_url && oldUser.avatar_url.startsWith('/api/avatars/')) {
    const oldName = path.basename(oldUser.avatar_url);
    const oldPath = path.join(avatarsDir, oldName);
    if (oldName !== filename && fs.existsSync(oldPath)) {
      fs.rmSync(oldPath, { force: true });
    }
  }

  return handleGetMe(db, auth);
}

export function handleListDevices(db: DatabaseSync, auth: AuthContext) {
  const items = db
    .prepare(`
      SELECT id, platform, device_name, last_seen_at
      FROM devices
      WHERE uid = ?
      ORDER BY last_seen_at DESC
    `)
    .all(auth.uid) as Array<{
    id: string;
    platform: string;
    device_name: string;
    last_seen_at: number;
  }>;

  return {
    items: items.map((d) => ({
      ...d,
      current: d.id === auth.deviceId,
    })),
  };
}

export async function handleRevokeDevice(
  db: DatabaseSync,
  auth: AuthContext,
  deviceId: string,
): Promise<{ ok: true }> {
  await runWriteTx(db, () => {
    const result = db
      .prepare('DELETE FROM devices WHERE id = ? AND uid = ?')
      .run(deviceId, auth.uid);
    if (result.changes === 0) {
      throw new HttpError(404, '设备不存在');
    }
  });
  return { ok: true };
}

export async function handleAdminCreateInvite(
  db: DatabaseSync,
  auth: AuthContext,
  req: http.IncomingMessage,
) {
  requireAdmin(auth);
  const body = await readJsonBody(req);
  const hoursRaw = Number(body.expires_in_hours ?? 72);
  const hours = Number.isFinite(hoursRaw) && hoursRaw > 0 && hoursRaw <= 24 * 365 ? hoursRaw : 72;
  const now = Date.now();
  const expiresAt = now + Math.round(hours * 3600 * 1000);
  const code = generateInviteCode();

  await runWriteTx(db, () => {
    db.prepare(`
      INSERT INTO invite_codes (code, created_by, used_by, expires_at, created_at)
      VALUES (?, ?, NULL, ?, ?)
    `).run(code, auth.uid, expiresAt, now);
  });

  return {
    ok: true,
    code,
    created_by: auth.uid,
    used_by: null,
    expires_at: expiresAt,
    created_at: now,
  };
}

export function handleAdminListInvites(db: DatabaseSync, auth: AuthContext) {
  requireAdmin(auth);
  const now = Date.now();
  const rows = db
    .prepare(`
      SELECT code, created_by, used_by, expires_at, created_at
      FROM invite_codes
      ORDER BY created_at DESC
    `)
    .all() as Array<{
    code: string;
    created_by: number;
    used_by: number | null;
    expires_at: number;
    created_at: number;
  }>;

  return {
    items: rows.map((row) => ({
      ...row,
      status: row.used_by !== null ? 'used' : row.expires_at <= now ? 'expired' : 'active',
    })),
  };
}

export async function handleAdminDeleteInvite(
  db: DatabaseSync,
  auth: AuthContext,
  code: string,
): Promise<{ ok: true }> {
  requireAdmin(auth);
  const normalized = code.trim().toUpperCase();
  await runWriteTx(db, () => {
    const existing = db
      .prepare('SELECT code, used_by FROM invite_codes WHERE code = ?')
      .get(normalized) as { code: string; used_by: number | null } | undefined;
    if (!existing) {
      throw new HttpError(404, '邀请码不存在');
    }
    if (existing.used_by !== null) {
      throw new HttpError(409, '该邀请码已被使用，无法作废');
    }
    db.prepare('DELETE FROM invite_codes WHERE code = ?').run(normalized);
  });
  return { ok: true };
}

function normalizePlatform(raw: string): string {
  const lower = raw.trim().toLowerCase();
  if (lower === 'win' || lower === 'windows' || lower === 'electron') return 'win';
  if (lower === 'android' || lower === 'flutter') return 'android';
  if (lower === 'bot') return 'bot';
  return 'win';
}
