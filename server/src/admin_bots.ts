import fs from 'node:fs';
import path from 'node:path';
import type http from 'node:http';
import type { DatabaseSync } from 'node:sqlite';

import type { AuthContext } from './auth.js';
import {
  generateRandomPassword,
  hashPassword,
  issueDeviceToken,
  newId,
} from './crypto.js';
import { ADMIN_UID, allocateBotUid, runWriteTx } from './db.js';
import { detectImageType, extractFileUpload, HttpError, readRawBody } from './http-utils.js';

const MAX_AVATAR_BYTES = 10 * 1024 * 1024;

function assertAdmin(auth: AuthContext): void {
  // 严格校验 uid === 10001 && role === 'admin'，否则返回 404 隐藏管理员接口存在性
  if (auth.uid !== ADMIN_UID || auth.role !== 'admin') {
    throw new HttpError(404, 'Not Found');
  }
}

export interface BotSummary {
  uid: number;
  role: string;
  nickname: string;
  avatar_url: string;
  created_at: number;
  device_count: number;
}

export function handleAdminListBots(
  db: DatabaseSync,
  auth: AuthContext,
): { items: BotSummary[] } {
  assertAdmin(auth);
  const rows = db
    .prepare(`
      SELECT u.uid, u.role, u.nickname, u.avatar_url, u.created_at,
             (SELECT COUNT(*) FROM devices d WHERE d.uid = u.uid) AS device_count
      FROM users u
      WHERE u.role = 'bot'
      ORDER BY u.uid ASC
    `)
    .all() as BotSummary[];

  return { items: rows };
}

export async function handleAdminCreateBot(
  db: DatabaseSync,
  auth: AuthContext,
  body: Record<string, unknown>,
): Promise<{
  ok: true;
  bot: BotSummary;
  password: string;
  device_id: string;
  token: string;
}> {
  assertAdmin(auth);
  const nickname = String(body.nickname ?? '').trim();
  if (!nickname || nickname.length > 32) {
    throw new HttpError(400, 'Bot 昵称不能为空且长度不能超过 32 个字符');
  }

  const customPassword = String(body.password ?? '').trim();
  const password = customPassword || generateRandomPassword(14);
  if (password.length < 6) {
    throw new HttpError(400, '密码长度至少为 6 位');
  }

  const now = Date.now();
  const { raw, hash } = issueDeviceToken();
  const deviceId = newId('bot');

  const botUid = await runWriteTx(db, () => {
    const nextUid = allocateBotUid(db);
    db.prepare(`
      INSERT INTO users (uid, role, nickname, avatar_url, password_hash, created_at)
      VALUES (?, 'bot', ?, '', ?, ?)
    `).run(nextUid, nickname, hashPassword(password), now);

    db.prepare(`
      INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
      VALUES (?, ?, 'bot', ?, ?, '', '', ?)
    `).run(deviceId, nextUid, `bot-${nickname}`, hash, now);

    return nextUid;
  });

  return {
    ok: true,
    bot: {
      uid: botUid,
      role: 'bot',
      nickname,
      avatar_url: '',
      created_at: now,
      device_count: 1,
    },
    password,
    device_id: deviceId,
    token: raw,
  };
}

export async function handleAdminUpdateBot(
  db: DatabaseSync,
  auth: AuthContext,
  botUid: number,
  body: Record<string, unknown>,
): Promise<{ ok: true; bot: BotSummary }> {
  assertAdmin(auth);
  if (!Number.isInteger(botUid) || botUid < 90001) {
    throw new HttpError(400, '无效的 Bot UID');
  }

  const nickname = String(body.nickname ?? '').trim();
  if (!nickname || nickname.length > 32) {
    throw new HttpError(400, 'Bot 昵称不能为空且长度不能超过 32 个字符');
  }

  await runWriteTx(db, () => {
    const existing = db
      .prepare("SELECT uid FROM users WHERE uid = ? AND role = 'bot'")
      .get(botUid);
    if (!existing) {
      throw new HttpError(404, '未找到该 Bot 账号');
    }
    db.prepare('UPDATE users SET nickname = ? WHERE uid = ?').run(nickname, botUid);
  });

  const row = db
    .prepare(`
      SELECT u.uid, u.role, u.nickname, u.avatar_url, u.created_at,
             (SELECT COUNT(*) FROM devices d WHERE d.uid = u.uid) AS device_count
      FROM users u
      WHERE u.uid = ?
    `)
    .get(botUid) as BotSummary;

  return { ok: true, bot: row };
}

export async function handleAdminUploadBotAvatar(
  db: DatabaseSync,
  auth: AuthContext,
  botUid: number,
  req: http.IncomingMessage,
  avatarsDir: string,
): Promise<{ ok: true; bot: BotSummary }> {
  assertAdmin(auth);
  if (!Number.isInteger(botUid) || botUid < 90001) {
    throw new HttpError(400, '无效的 Bot UID');
  }

  const exists = db
    .prepare("SELECT uid FROM users WHERE uid = ? AND role = 'bot'")
    .get(botUid);
  if (!exists) {
    throw new HttpError(404, '未找到该 Bot 账号');
  }

  const rawBody = await readRawBody(req, MAX_AVATAR_BYTES + 128 * 1024);
  const extracted = extractFileUpload(
    rawBody,
    String(req.headers['content-type'] || ''),
    `bot_${botUid}.png`,
  );

  if (extracted.bytes.length === 0) {
    throw new HttpError(400, '头像文件内容为空');
  }
  if (extracted.bytes.length > MAX_AVATAR_BYTES) {
    throw new HttpError(413, '头像大小不能超过 10MB');
  }

  const detected = detectImageType(extracted.bytes);
  if (!detected) {
    throw new HttpError(400, '头像仅支持 jpg、png、webp 格式');
  }

  fs.mkdirSync(avatarsDir, { recursive: true });
  const filename = `${botUid}_${Date.now()}.${detected.ext}`;
  fs.writeFileSync(path.join(avatarsDir, filename), extracted.bytes);
  const avatarUrl = `/api/avatars/${filename}`;

  await runWriteTx(db, () => {
    db.prepare('UPDATE users SET avatar_url = ? WHERE uid = ?').run(avatarUrl, botUid);
  });

  const row = db
    .prepare(`
      SELECT u.uid, u.role, u.nickname, u.avatar_url, u.created_at,
             (SELECT COUNT(*) FROM devices d WHERE d.uid = u.uid) AS device_count
      FROM users u
      WHERE u.uid = ?
    `)
    .get(botUid) as BotSummary;

  return { ok: true, bot: row };
}

export async function handleAdminIssueBotToken(
  db: DatabaseSync,
  auth: AuthContext,
  botUid: number,
  body: Record<string, unknown>,
): Promise<{ ok: true; uid: number; device_id: string; token: string }> {
  assertAdmin(auth);
  if (!Number.isInteger(botUid) || botUid < 90001) {
    throw new HttpError(400, '无效的 Bot UID');
  }

  const deviceName = String(body.device_name ?? `bot-${botUid}`).trim() || `bot-${botUid}`;
  const { raw, hash } = issueDeviceToken();
  const deviceId = newId('bot');
  const now = Date.now();

  await runWriteTx(db, () => {
    const exists = db
      .prepare("SELECT uid FROM users WHERE uid = ? AND role = 'bot'")
      .get(botUid);
    if (!exists) {
      throw new HttpError(404, '未找到该 Bot 账号');
    }
    db.prepare(`
      INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
      VALUES (?, ?, 'bot', ?, ?, '', '', ?)
    `).run(deviceId, botUid, deviceName, hash, now);
  });

  return {
    ok: true,
    uid: botUid,
    device_id: deviceId,
    token: raw,
  };
}

export async function handleAdminDeleteBot(
  db: DatabaseSync,
  auth: AuthContext,
  botUid: number,
): Promise<{ ok: true; uid: number }> {
  assertAdmin(auth);
  if (!Number.isInteger(botUid) || botUid < 90001) {
    throw new HttpError(400, '无效的 Bot UID');
  }

  const changes = await runWriteTx(db, () => {
    return db.prepare("DELETE FROM users WHERE uid = ? AND role = 'bot'").run(botUid).changes;
  });
  if (changes === 0) {
    throw new HttpError(404, '未找到该 Bot 账号');
  }
  return { ok: true, uid: botUid };
}
