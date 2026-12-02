import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';

import { generateRandomPassword, hashPassword } from './crypto.js';
import { SERVER_ROOT } from './env.js';

export const DATA_DIR = path.join(SERVER_ROOT, 'data');
export const AVATARS_DIR = path.join(DATA_DIR, 'avatars');
export const UPLOADS_DIR = path.join(DATA_DIR, 'uploads');
export const DB_PATH = path.join(DATA_DIR, 'qingyu.db');

export const ADMIN_UID = 10001;
export const BOT_DSH_UID = 90001;
export const HUMAN_UID_LIMIT = 90000;

export interface InitializedAdmin {
  uid: number;
  password: string;
}

export interface DatabaseContext {
  db: DatabaseSync;
  dbPath: string;
  avatarsDir: string;
  uploadsDir: string;
  initializedAdmin: InitializedAdmin | null;
}

/**
 * 进程内串行写队列：所有写操作排队进入单一 DatabaseSync 写连接，避免并发 BEGIN 阻塞事件循环。
 */
let writeQueueTail: Promise<unknown> = Promise.resolve();

export function withWriteQueue<T>(fn: () => T): Promise<T> {
  const run = writeQueueTail.then(fn, fn);
  writeQueueTail = run.then(
    () => undefined,
    () => undefined,
  );
  return run;
}

/**
 * 在串行写队列 + BEGIN IMMEDIATE 事务中执行同步数据库写入。
 */
export function runWriteTx<T>(db: DatabaseSync, fn: () => T): Promise<T> {
  return withWriteQueue(() => {
    db.exec('BEGIN IMMEDIATE');
    try {
      const result = fn();
      db.exec('COMMIT');
      return result;
    } catch (err) {
      try {
        db.exec('ROLLBACK');
      } catch {
        // 忽略回滚二次异常
      }
      throw err;
    }
  });
}

/**
 * 人类用户号段（10001 ~ 89999）显式取号，彻底隔离 Bot 号段（90001+）。
 * 必须在 BEGIN IMMEDIATE 事务内调用。
 */
export function allocateHumanUid(db: DatabaseSync): number {
  const row = db
    .prepare('SELECT COALESCE(MAX(uid), 10000) + 1 AS next_uid FROM users WHERE uid < 90000')
    .get() as { next_uid: number };

  if (row.next_uid >= HUMAN_UID_LIMIT) {
    throw new Error('Human UID pool exhausted');
  }
  return row.next_uid;
}

export function openDatabase({
  dbPath = DB_PATH,
  avatarsDir = AVATARS_DIR,
  uploadsDir = UPLOADS_DIR,
}: {
  dbPath?: string;
  avatarsDir?: string;
  uploadsDir?: string;
} = {}): DatabaseContext {
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });
  fs.mkdirSync(avatarsDir, { recursive: true });
  fs.mkdirSync(uploadsDir, { recursive: true });

  const db = new DatabaseSync(dbPath);

  // v2.3 PRAGMA 规范：WAL + NORMAL + 外键开启 + 小值 busy_timeout 兜底
  db.exec('PRAGMA journal_mode = WAL;');
  db.exec('PRAGMA synchronous = NORMAL;');
  db.exec('PRAGMA foreign_keys = ON;');
  db.exec('PRAGMA busy_timeout = 1000;');

  // v2.3 完整建表 DDL
  db.exec(`
    -- 用户：人类号段 10001~89999，Bot 号段 90001+（严禁 AUTOINCREMENT）
    CREATE TABLE IF NOT EXISTS users (
      uid           INTEGER PRIMARY KEY,
      role          TEXT NOT NULL DEFAULT 'member',
      nickname      TEXT NOT NULL,
      avatar_url    TEXT NOT NULL DEFAULT '',
      password_hash TEXT NOT NULL,
      created_at    INTEGER NOT NULL
    );

    -- 群：GID 独立命名空间（100001 起）
    CREATE TABLE IF NOT EXISTS groups (
      gid        INTEGER PRIMARY KEY AUTOINCREMENT,
      title      TEXT NOT NULL,
      owner_uid  INTEGER NOT NULL REFERENCES users(uid),
      created_at INTEGER NOT NULL
    );

    -- 设备：一设备一 token（仅存 sha256）
    CREATE TABLE IF NOT EXISTS devices (
      id            TEXT PRIMARY KEY,
      uid           INTEGER NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
      platform      TEXT NOT NULL,
      device_name   TEXT NOT NULL,
      token_hash    TEXT NOT NULL UNIQUE,
      push_provider TEXT NOT NULL DEFAULT '',
      push_url      TEXT NOT NULL DEFAULT '',
      last_seen_at  INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_devices_uid ON devices(uid);

    -- 会话：dm:<u1>_<u2> | group:<gid>
    CREATE TABLE IF NOT EXISTS rooms (
      id         TEXT PRIMARY KEY,
      type       TEXT NOT NULL,
      title      TEXT NOT NULL DEFAULT '',
      last_seq   INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL
    );

    -- 成员 + 各自已读游标
    CREATE TABLE IF NOT EXISTS room_members (
      room_id   TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
      uid       INTEGER NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
      role      TEXT NOT NULL DEFAULT 'member',
      read_seq  INTEGER NOT NULL DEFAULT 0,
      joined_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, uid)
    );
    CREATE INDEX IF NOT EXISTS idx_members_uid ON room_members(uid);

    -- 消息：双唯一约束 + client_msg_id 强制 NOT NULL
    CREATE TABLE IF NOT EXISTS messages (
      id               TEXT PRIMARY KEY,
      room_id          TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
      seq              INTEGER NOT NULL,
      sender_uid       INTEGER NOT NULL,
      client_msg_id    TEXT NOT NULL,
      reply_to_id      TEXT,
      text             TEXT NOT NULL DEFAULT '',
      attachments_json TEXT NOT NULL DEFAULT '[]',
      created_at       INTEGER NOT NULL,
      edited_at        INTEGER,
      deleted_at       INTEGER,
      UNIQUE(room_id, seq),
      UNIQUE(room_id, sender_uid, client_msg_id)
    );
    CREATE INDEX IF NOT EXISTS idx_messages_room_seq ON messages(room_id, seq);

    -- 邀请码
    CREATE TABLE IF NOT EXISTS invite_codes (
      code       TEXT PRIMARY KEY,
      created_by INTEGER NOT NULL DEFAULT 10001,
      used_by    INTEGER,
      expires_at INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    );

    -- 附件元数据（sha256 去重 + ref_count 维护）
    CREATE TABLE IF NOT EXISTS media (
      id           TEXT PRIMARY KEY,
      sha256       TEXT NOT NULL,
      kind         TEXT NOT NULL,
      name         TEXT NOT NULL,
      mime         TEXT NOT NULL,
      size         INTEGER NOT NULL,
      duration     REAL NOT NULL DEFAULT 0,
      disk_path    TEXT NOT NULL,
      thumb_path   TEXT NOT NULL DEFAULT '',
      uploader_uid INTEGER NOT NULL,
      ref_count    INTEGER NOT NULL DEFAULT 0,
      created_at   INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_media_sha256 ON media(sha256);
    CREATE INDEX IF NOT EXISTS idx_media_orphan ON media(ref_count);

    -- 好友关系与申请
    CREATE TABLE IF NOT EXISTS friendships (
      id            TEXT PRIMARY KEY,
      requester_uid INTEGER NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
      addressee_uid INTEGER NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
      status        TEXT NOT NULL DEFAULT 'pending',
      note          TEXT NOT NULL DEFAULT '',
      created_at    INTEGER NOT NULL,
      updated_at    INTEGER NOT NULL,
      UNIQUE(requester_uid, addressee_uid)
    );
    CREATE INDEX IF NOT EXISTS idx_friendships_req ON friendships(requester_uid, status);
    CREATE INDEX IF NOT EXISTS idx_friendships_addr ON friendships(addressee_uid, status);
  `);

  const initializedAdmin = bootstrapSequencesAndAdmin(db);

  return {
    db,
    dbPath,
    avatarsDir,
    uploadsDir,
    initializedAdmin,
  };
}

/**
 * 严格遵守外键初始化顺序：
 * 1) 先插入 Bot 90001
 * 2) 再推高 groups 起点至 100001+（依赖 owner_uid = 90001 外键）
 * 3) 若人类用户表为空，初始化管理员 10001 并建立默认 dm:10001_90001 会话
 */
function bootstrapSequencesAndAdmin(db: DatabaseSync): InitializedAdmin | null {
  const now = Date.now();

  // 第 1 步：初始化 Bot 90001（必须先于 groups 起点初始化）
  db.prepare(`
    INSERT OR IGNORE INTO users (uid, role, nickname, avatar_url, password_hash, created_at)
    VALUES (?, 'bot', ?, '', '-', ?)
  `).run(BOT_DSH_UID, 'DSH', now);

  // 第 2 步：推高 groups 起点至 100001+
  const hasGroupSeq = db
    .prepare("SELECT 1 FROM sqlite_sequence WHERE name = 'groups'")
    .get();
  if (!hasGroupSeq) {
    db.exec(`
      INSERT INTO groups (gid, title, owner_uid, created_at)
        VALUES (100000, '__reserved__', ${BOT_DSH_UID}, 0);
      DELETE FROM groups WHERE gid = 100000;
    `);
  }

  // 第 3 步：若尚无人类用户，自动初始化管理员 10001
  const humanCount = (
    db.prepare('SELECT COUNT(*) AS cnt FROM users WHERE uid < 90000').get() as { cnt: number }
  ).cnt;

  if (humanCount > 0) {
    return null;
  }

  const initialPassword = generateRandomPassword(14);
  db.exec('BEGIN IMMEDIATE');
  try {
    db.prepare(`
      INSERT INTO users (uid, role, nickname, avatar_url, password_hash, created_at)
      VALUES (?, 'admin', ?, '', ?, ?)
    `).run(ADMIN_UID, '管理员', hashPassword(initialPassword), now);

    // 预建管理员与 DSH Bot 90001 的私聊会话
    const dmId = `dm:${ADMIN_UID}_${BOT_DSH_UID}`;
    db.prepare(`
      INSERT OR IGNORE INTO rooms (id, type, title, last_seq, updated_at)
      VALUES (?, 'dm', '', 0, ?)
    `).run(dmId, now);
    db.prepare(`
      INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, 'member', 0, ?)
    `).run(dmId, ADMIN_UID, now);
    db.prepare(`
      INSERT OR IGNORE INTO room_members (room_id, uid, role, read_seq, joined_at)
      VALUES (?, ?, 'member', 0, ?)
    `).run(dmId, BOT_DSH_UID, now);

    db.exec('COMMIT');
  } catch (err) {
    db.exec('ROLLBACK');
    throw err;
  }

  return { uid: ADMIN_UID, password: initialPassword };
}
