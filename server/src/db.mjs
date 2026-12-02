import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

import { generateRandomPassword, hashPassword } from './crypto.mjs';
import { SERVER_ROOT } from './env.mjs';

export const DATA_DIR = path.join(SERVER_ROOT, 'data');
export const AVATARS_DIR = path.join(DATA_DIR, 'avatars');
export const DB_PATH = path.join(DATA_DIR, 'qingyu.db');

export function openDatabase({ dbPath = DB_PATH, avatarsDir = AVATARS_DIR } = {}) {
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  fs.mkdirSync(avatarsDir, { recursive: true });

  const db = new DatabaseSync(dbPath);
  db.exec('PRAGMA journal_mode = WAL;');
  db.exec('PRAGMA foreign_keys = ON;');

  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      uid TEXT PRIMARY KEY,
      nickname TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      avatar_url TEXT,
      role TEXT NOT NULL DEFAULT 'user',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sessions (
      token TEXT PRIMARY KEY,
      uid TEXT NOT NULL,
      created_at TEXT NOT NULL,
      FOREIGN KEY (uid) REFERENCES users(uid) ON DELETE CASCADE
    );

    CREATE TABLE IF NOT EXISTS invites (
      code TEXT PRIMARY KEY,
      max_uses INTEGER NOT NULL DEFAULT 1,
      used_count INTEGER NOT NULL DEFAULT 0,
      note TEXT,
      created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS conversations (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      type TEXT NOT NULL,
      avatar_url TEXT,
      updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS messages (
      id TEXT PRIMARY KEY,
      conversation_id TEXT NOT NULL,
      seq INTEGER NOT NULL,
      sender_id TEXT NOT NULL,
      content TEXT NOT NULL,
      recalled INTEGER NOT NULL DEFAULT 0,
      recalled_by TEXT,
      recalled_at TEXT,
      created_at TEXT NOT NULL,
      UNIQUE (conversation_id, seq),
      FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE
    );

    CREATE INDEX IF NOT EXISTS idx_messages_conv_seq
      ON messages (conversation_id, seq);
  `);

  const initializedAdmin = ensureInitialBootstrap(db);
  return { db, initializedAdmin };
}

function ensureInitialBootstrap(db) {
  const now = new Date().toISOString();
  const userCount = db.prepare('SELECT COUNT(*) AS cnt FROM users').get().cnt;
  let initializedAdmin = null;

  if (userCount === 0) {
    const adminUid = (process.env.ADMIN_UID || '10001').trim() || '10001';
    const initialPassword = generateRandomPassword(14);
    db.prepare(`
      INSERT INTO users (uid, nickname, password_hash, avatar_url, role, created_at, updated_at)
      VALUES (?, ?, ?, NULL, 'admin', ?, ?)
    `).run(adminUid, '管理员', hashPassword(initialPassword), now, now);

    initializedAdmin = { uid: adminUid, password: initialPassword };
  }

  const convCount = db.prepare('SELECT COUNT(*) AS cnt FROM conversations').get().cnt;
  if (convCount === 0) {
    const lobbyId = 'group:100001';
    db.prepare(`
      INSERT INTO conversations (id, title, type, avatar_url, updated_at)
      VALUES (?, ?, 'group', NULL, ?)
    `).run(lobbyId, '青屿大厅', now);

    const firstAdmin = db.prepare('SELECT uid FROM users ORDER BY created_at ASC LIMIT 1').get();
    const senderUid = firstAdmin ? firstAdmin.uid : '10001';
    db.prepare(`
      INSERT INTO messages (id, conversation_id, seq, sender_id, content, recalled, created_at)
      VALUES (?, ?, 1, ?, ?, 0, ?)
    `).run(
      `${lobbyId}_1`,
      lobbyId,
      senderUid,
      '欢迎来到青屿自托管服务器！可在「设置」中修改昵称、头像与登录密码。',
      now,
    );
  }

  return initializedAdmin;
}
