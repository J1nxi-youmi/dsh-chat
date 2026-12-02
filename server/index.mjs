import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

import { generateToken, hashPassword, verifyPassword } from './src/crypto.mjs';
import { AVATARS_DIR, DB_PATH, openDatabase } from './src/db.mjs';
import { loadEnvFile } from './src/env.mjs';
import { PluginHookRegistry } from './src/hooks.mjs';

loadEnvFile();

const MAX_JSON_BYTES = 1024 * 1024; // 1MB
const MAX_AVATAR_BYTES = 2 * 1024 * 1024; // 2MB

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

async function readRawBody(req, maxBytes) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) {
      const err = new Error(`请求体超过最大限制（${Math.round(maxBytes / 1024 / 1024)}MB）`);
      err.statusCode = 413;
      throw err;
    }
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function readJsonBody(req) {
  const buf = await readRawBody(req, MAX_JSON_BYTES);
  if (buf.length === 0) return {};
  try {
    const parsed = JSON.parse(buf.toString('utf8'));
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      const err = new Error('请求体必须为 JSON 对象');
      err.statusCode = 400;
      throw err;
    }
    return parsed;
  } catch (err) {
    if (err.statusCode) throw err;
    const parseErr = new Error('请求体 JSON 格式错误');
    parseErr.statusCode = 400;
    throw parseErr;
  }
}

function detectImageType(buf) {
  if (
    buf.length >= 8 &&
    buf[0] === 0x89 &&
    buf[1] === 0x50 &&
    buf[2] === 0x4e &&
    buf[3] === 0x47
  ) {
    return { ext: 'png', mime: 'image/png' };
  }
  if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) {
    return { ext: 'jpg', mime: 'image/jpeg' };
  }
  if (
    buf.length >= 12 &&
    buf[0] === 0x52 &&
    buf[1] === 0x49 &&
    buf[2] === 0x46 &&
    buf[3] === 0x46 &&
    buf[8] === 0x57 &&
    buf[9] === 0x45 &&
    buf[10] === 0x42 &&
    buf[11] === 0x50
  ) {
    return { ext: 'webp', mime: 'image/webp' };
  }
  return null;
}

/**
 * 兼容 raw 二进制图片上传与标准 multipart/form-data 上传。
 */
function extractAvatarBytes(rawBody, contentTypeHeader) {
  const ct = (contentTypeHeader || '').toLowerCase();
  if (!ct.includes('multipart/form-data')) {
    return rawBody;
  }

  const boundaryMatch = contentTypeHeader.match(/boundary=([^;\s]+)/i);
  if (!boundaryMatch) {
    const err = new Error('无效的 multipart/form-data 边界');
    err.statusCode = 400;
    throw err;
  }
  const boundary = boundaryMatch[1].replace(/^"|"$/g, '');
  const marker = Buffer.from(`--${boundary}`);
  const headerSep = Buffer.from('\r\n\r\n');

  let pos = rawBody.indexOf(marker);
  while (pos !== -1) {
    const partStart = pos + marker.length;
    if (rawBody.subarray(partStart, partStart + 2).equals(Buffer.from('--'))) {
      break;
    }
    const nextPos = rawBody.indexOf(marker, partStart);
    if (nextPos === -1) break;

    const headerEnd = rawBody.indexOf(headerSep, partStart);
    if (headerEnd !== -1 && headerEnd < nextPos) {
      const headersText = rawBody.subarray(partStart, headerEnd).toString('utf8');
      if (/filename=/i.test(headersText)) {
        // 去掉尾部 \r\n
        const dataStart = headerEnd + headerSep.length;
        let dataEnd = nextPos;
        if (dataEnd >= 2 && rawBody[dataEnd - 2] === 0x0d && rawBody[dataEnd - 1] === 0x0a) {
          dataEnd -= 2;
        }
        return rawBody.subarray(dataStart, dataEnd);
      }
    }
    pos = nextPos;
  }

  const err = new Error('未在表单中找到头像文件字段');
  err.statusCode = 400;
  throw err;
}

function resolvePublicOrigin(req, port) {
  const configured = (process.env.PUBLIC_URL || '').trim().replace(/\/+$/, '');
  if (configured) return configured;

  const protoHeader = (req.headers['x-forwarded-proto'] || '').toString().split(',')[0].trim();
  const proto = protoHeader || 'http';
  const host = (req.headers['x-forwarded-host'] || req.headers.host || `127.0.0.1:${port}`)
    .toString()
    .split(',')[0]
    .trim();
  return `${proto}://${host}`;
}

function formatProfile(user) {
  return {
    uid: user.uid,
    nickname: user.nickname,
    display_name: user.nickname || user.uid,
    avatar_url: user.avatar_url || null,
    role: user.role,
  };
}

export function createQingyuServer({
  port = Number(process.env.PORT || 3000),
  host = process.env.HOST || '0.0.0.0',
  serverName = (process.env.SERVER_NAME || '青屿').trim() || '青屿',
  dbPath = DB_PATH,
  avatarsDir = AVATARS_DIR,
  hooks = new PluginHookRegistry(),
} = {}) {
  const { db, initializedAdmin } = openDatabase({ dbPath, avatarsDir });

  function getAuthUser(req) {
    const authHeader = (req.headers.authorization || '').toString();
    const match = authHeader.match(/^Bearer\s+(.+)$/i);
    if (!match) return null;
    const token = match[1].trim();
    if (!token) return null;

    const row = db
      .prepare(`
        SELECT u.uid, u.nickname, u.avatar_url, u.role, s.token
        FROM sessions s
        JOIN users u ON u.uid = s.uid
        WHERE s.token = ?
      `)
      .get(token);
    return row || null;
  }

  function insertMessage({ conversationId, senderUid, content }) {
    const conv = db.prepare('SELECT id FROM conversations WHERE id = ?').get(conversationId);
    if (!conv) {
      const err = new Error(`会话不存在：${conversationId}`);
      err.statusCode = 404;
      throw err;
    }

    const now = new Date().toISOString();
    const maxRow = db
      .prepare('SELECT COALESCE(MAX(seq), 0) AS max_seq FROM messages WHERE conversation_id = ?')
      .get(conversationId);
    const nextSeq = Number(maxRow.max_seq) + 1;
    const id = `${conversationId}_${nextSeq}`;

    db.prepare(`
      INSERT INTO messages (id, conversation_id, seq, sender_id, content, recalled, created_at)
      VALUES (?, ?, ?, ?, ?, 0, ?)
    `).run(id, conversationId, nextSeq, senderUid, content, now);

    db.prepare('UPDATE conversations SET updated_at = ? WHERE id = ?').run(now, conversationId);

    const sender = db
      .prepare('SELECT uid, nickname, avatar_url FROM users WHERE uid = ?')
      .get(senderUid);

    return {
      id,
      conversation_id: conversationId,
      seq: nextSeq,
      sender_id: senderUid,
      sender_name: sender ? sender.nickname || sender.uid : senderUid,
      sender_avatar_url: sender ? sender.avatar_url || null : null,
      content,
      recalled: false,
      recalled_by: null,
      created_at: now,
    };
  }

  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
      const pathname = url.pathname;
      const method = (req.method || 'GET').toUpperCase();

      // 1) 握手接口：GET /api/handshake
      if (method === 'GET' && pathname === '/api/handshake') {
        const origin = resolvePublicOrigin(req, port);
        return sendJson(res, 200, {
          protocol: 'qingyu',
          protocol_version: '1.0',
          server_name: serverName,
          api: `${origin}/api`,
        });
      }

      // 2) 头像静态访问：GET /api/avatars/:filename
      if (method === 'GET' && pathname.startsWith('/api/avatars/')) {
        const filename = decodeURIComponent(pathname.slice('/api/avatars/'.length));
        if (!/^[a-zA-Z0-9._-]+$/.test(filename)) {
          return sendJson(res, 400, { error: '非法文件名' });
        }
        const filePath = path.join(avatarsDir, filename);
        if (!fs.existsSync(filePath)) {
          return sendJson(res, 404, { error: '头像不存在' });
        }
        const ext = path.extname(filename).toLowerCase();
        const mime =
          ext === '.png'
            ? 'image/png'
            : ext === '.webp'
              ? 'image/webp'
              : 'image/jpeg';
        const data = fs.readFileSync(filePath);
        res.writeHead(200, {
          'Content-Type': mime,
          'Content-Length': data.length,
          'Cache-Control': 'public, max-age=86400',
        });
        return res.end(data);
      }

      // 3) 登录：POST /api/auth/login
      if (method === 'POST' && pathname === '/api/auth/login') {
        const body = await readJsonBody(req);
        const uid = (body.uid ?? '').toString().trim();
        const password = (body.password ?? '').toString();
        if (!uid || !password) {
          return sendJson(res, 400, { error: '请提供 UID 和密码' });
        }

        const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(uid);
        if (!user || !verifyPassword(password, user.password_hash)) {
          return sendJson(res, 401, { error: 'UID 或密码错误' });
        }

        const token = generateToken();
        const now = new Date().toISOString();
        db.prepare('INSERT INTO sessions (token, uid, created_at) VALUES (?, ?, ?)').run(
          token,
          user.uid,
          now,
        );

        return sendJson(res, 200, {
          token,
          ...formatProfile(user),
        });
      }

      // 4) 邀请码注册：POST /api/auth/register
      if (method === 'POST' && pathname === '/api/auth/register') {
        const body = await readJsonBody(req);
        const uid = (body.uid ?? '').toString().trim();
        const password = (body.password ?? '').toString();
        const nickname = (body.nickname ?? uid).toString().trim();
        const inviteCode = (body.invite_code ?? '').toString().trim().toUpperCase();

        if (!/^[a-zA-Z0-9_-]{3,32}$/.test(uid)) {
          return sendJson(res, 400, { error: 'UID 需为 3~32 位字母、数字、下划线或短横线' });
        }
        if (password.length < 6) {
          return sendJson(res, 400, { error: '密码长度至少为 6 位' });
        }
        const invite = db.prepare('SELECT * FROM invites WHERE code = ?').get(inviteCode);
        if (!invite || invite.used_count >= invite.max_uses) {
          return sendJson(res, 403, { error: '邀请码无效或已用尽' });
        }
        const exists = db.prepare('SELECT uid FROM users WHERE uid = ?').get(uid);
        if (exists) {
          return sendJson(res, 409, { error: '该 UID 已被注册' });
        }

        const now = new Date().toISOString();
        db.prepare(`
          INSERT INTO users (uid, nickname, password_hash, avatar_url, role, created_at, updated_at)
          VALUES (?, ?, ?, NULL, 'user', ?, ?)
        `).run(uid, nickname.slice(0, 32) || uid, hashPassword(password), now, now);

        db.prepare('UPDATE invites SET used_count = used_count + 1 WHERE code = ?').run(inviteCode);

        const token = generateToken();
        db.prepare('INSERT INTO sessions (token, uid, created_at) VALUES (?, ?, ?)').run(
          token,
          uid,
          now,
        );

        const created = db.prepare('SELECT * FROM users WHERE uid = ?').get(uid);
        return sendJson(res, 201, {
          token,
          ...formatProfile(created),
        });
      }

      // ---- 以下接口均需要 Bearer Token 鉴权 ----
      const auth = getAuthUser(req);
      if (!auth) {
        return sendJson(res, 401, { error: '未登录或登录凭证已失效，请重新登录' });
      }

      // 5) 修改密码：POST /api/auth/password（成功后立即失效该账号全部旧 Token）
      if (method === 'POST' && pathname === '/api/auth/password') {
        const body = await readJsonBody(req);
        const oldPassword = (body.old_password ?? '').toString();
        const newPassword = (body.new_password ?? '').toString();

        if (!oldPassword || !newPassword) {
          return sendJson(res, 400, { error: '请提供原密码和新密码' });
        }
        if (newPassword.length < 6) {
          return sendJson(res, 400, { error: '新密码长度至少为 6 位' });
        }
        if (oldPassword === newPassword) {
          return sendJson(res, 400, { error: '新密码不能与原密码相同' });
        }

        const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid);
        if (!user || !verifyPassword(oldPassword, user.password_hash)) {
          return sendJson(res, 400, { error: '原密码不正确' });
        }

        const now = new Date().toISOString();
        db.prepare('UPDATE users SET password_hash = ?, updated_at = ? WHERE uid = ?').run(
          hashPassword(newPassword),
          now,
          auth.uid,
        );
        // 失效所有旧 Token
        db.prepare('DELETE FROM sessions WHERE uid = ?').run(auth.uid);

        return sendJson(res, 200, { ok: true, message: '密码已修改，请重新登录' });
      }

      // 6) 获取个人资料：GET /api/profile
      if (method === 'GET' && pathname === '/api/profile') {
        const user = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid);
        return sendJson(res, 200, formatProfile(user));
      }

      // 7) 修改昵称：PATCH /api/profile
      if (method === 'PATCH' && pathname === '/api/profile') {
        const body = await readJsonBody(req);
        const nickname = (body.nickname ?? '').toString().trim();
        if (!nickname || nickname.length > 32) {
          return sendJson(res, 400, { error: '昵称不能为空且长度不能超过 32 个字符' });
        }

        const now = new Date().toISOString();
        db.prepare('UPDATE users SET nickname = ?, updated_at = ? WHERE uid = ?').run(
          nickname,
          now,
          auth.uid,
        );
        const updated = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid);
        return sendJson(res, 200, formatProfile(updated));
      }

      // 8) 上传头像：POST /api/profile/avatar（限制 ≤ 2MB，仅支持 jpg/png/webp）
      if (method === 'POST' && pathname === '/api/profile/avatar') {
        const rawBody = await readRawBody(req, MAX_AVATAR_BYTES + 64 * 1024);
        const imageBytes = extractAvatarBytes(rawBody, req.headers['content-type'] || '');
        if (!imageBytes || imageBytes.length === 0) {
          return sendJson(res, 400, { error: '头像文件内容为空' });
        }
        if (imageBytes.length > MAX_AVATAR_BYTES) {
          return sendJson(res, 413, { error: '头像图片不能超过 2MB' });
        }

        const detected = detectImageType(imageBytes);
        if (!detected) {
          return sendJson(res, 400, { error: '仅支持 jpg、png、webp 格式的图片' });
        }

        const safeUid = auth.uid.replace(/[^a-zA-Z0-9_-]/g, '_');
        const filename = `${safeUid}_${Date.now()}.${detected.ext}`;
        const filePath = path.join(avatarsDir, filename);
        fs.writeFileSync(filePath, imageBytes);

        // 清理旧头像文件
        const current = db.prepare('SELECT avatar_url FROM users WHERE uid = ?').get(auth.uid);
        if (current && current.avatar_url && current.avatar_url.startsWith('/api/avatars/')) {
          const oldName = path.basename(current.avatar_url);
          const oldPath = path.join(avatarsDir, oldName);
          if (oldName !== filename && fs.existsSync(oldPath)) {
            fs.rmSync(oldPath, { force: true });
          }
        }

        const avatarUrl = `/api/avatars/${filename}`;
        const now = new Date().toISOString();
        db.prepare('UPDATE users SET avatar_url = ?, updated_at = ? WHERE uid = ?').run(
          avatarUrl,
          now,
          auth.uid,
        );

        const updated = db.prepare('SELECT * FROM users WHERE uid = ?').get(auth.uid);
        return sendJson(res, 200, formatProfile(updated));
      }

      // 9) 会话列表：GET /api/conversations
      if (method === 'GET' && pathname === '/api/conversations') {
        const rows = db
          .prepare(`
            SELECT c.id, c.title, c.type, c.avatar_url, c.updated_at,
                   m.content AS last_content, m.recalled AS last_recalled
            FROM conversations c
            LEFT JOIN messages m
              ON m.conversation_id = c.id
             AND m.seq = (SELECT MAX(seq) FROM messages WHERE conversation_id = c.id)
            ORDER BY c.updated_at DESC
          `)
          .all();

        const items = rows.map((row) => ({
          id: row.id,
          title: row.title,
          type: row.type,
          avatar_url: row.avatar_url || null,
          last_message: row.last_recalled ? '撤回了一条消息' : row.last_content || '',
          updated_at: row.updated_at,
          unread_count: 0,
        }));

        return sendJson(res, 200, { items });
      }

      // 10) 会话消息列表 / 发送消息：/api/conversations/:id/messages
      const convMessagesMatch = pathname.match(/^\/api\/conversations\/([^/]+)\/messages$/);
      if (convMessagesMatch) {
        const conversationId = decodeURIComponent(convMessagesMatch[1]);

        if (method === 'GET') {
          const conv = db.prepare('SELECT id FROM conversations WHERE id = ?').get(conversationId);
          if (!conv) {
            return sendJson(res, 404, { error: '会话不存在' });
          }
          const rows = db
            .prepare(`
              SELECT m.id, m.conversation_id, m.seq, m.sender_id, m.content,
                     m.recalled, m.recalled_by, m.recalled_at, m.created_at,
                     u.nickname AS sender_nickname, u.avatar_url AS sender_avatar_url
              FROM messages m
              LEFT JOIN users u ON u.uid = m.sender_id
              WHERE m.conversation_id = ?
              ORDER BY m.seq ASC
            `)
            .all(conversationId);

          const items = rows.map((r) => ({
            id: r.id,
            conversation_id: r.conversation_id,
            seq: r.seq,
            sender_id: r.sender_id,
            sender_name: r.sender_nickname || r.sender_id,
            sender_avatar_url: r.sender_avatar_url || null,
            content: r.recalled ? '' : r.content,
            recalled: Boolean(r.recalled),
            recalled_by: r.recalled_by || null,
            recalled_at: r.recalled_at || null,
            created_at: r.created_at,
          }));
          return sendJson(res, 200, { items });
        }

        if (method === 'POST') {
          const body = await readJsonBody(req);
          const content = (body.content ?? '').toString().trim();
          if (!content) {
            return sendJson(res, 400, { error: '消息内容不能为空' });
          }

          const message = insertMessage({
            conversationId,
            senderUid: auth.uid,
            content,
          });

          // 异步触发 Bot / 插件消息钩子（不阻塞主响应）
          queueMicrotask(() => {
            hooks.emitMessage({
              conversationId,
              message,
              sender: formatProfile(auth),
              reply: async (replyText, { senderUid = '90001' } = {}) =>
                insertMessage({
                  conversationId,
                  senderUid,
                  content: String(replyText),
                }),
            });
          });

          return sendJson(res, 201, message);
        }
      }

      // 11) 撤回消息（保留占位不破坏 seq 连续性）：POST /api/conversations/:id/messages/:seq/recall
      const recallMatch = pathname.match(
        /^\/api\/conversations\/([^/]+)\/messages\/(\d+)\/recall$/,
      );
      if (method === 'POST' && recallMatch) {
        const conversationId = decodeURIComponent(recallMatch[1]);
        const seq = Number(recallMatch[2]);

        const existing = db
          .prepare('SELECT * FROM messages WHERE conversation_id = ? AND seq = ?')
          .get(conversationId, seq);

        if (!existing) {
          return sendJson(res, 404, { error: '消息不存在' });
        }
        if (existing.sender_id !== auth.uid) {
          return sendJson(res, 403, { error: '只能撤回自己发送的消息' });
        }

        const now = new Date().toISOString();
        if (!existing.recalled) {
          db.prepare(`
            UPDATE messages
            SET recalled = 1, recalled_by = ?, recalled_at = ?
            WHERE conversation_id = ? AND seq = ?
          `).run(auth.uid, now, conversationId, seq);
        }

        queueMicrotask(() => {
          hooks.emitRecall({
            conversationId,
            seq,
            recalledBy: auth.uid,
          });
        });

        return sendJson(res, 200, {
          id: existing.id,
          conversation_id: conversationId,
          seq,
          recalled: true,
          recalled_by: auth.uid,
          recalled_at: existing.recalled_at || now,
        });
      }

      return sendJson(res, 404, { error: '接口不存在' });
    } catch (err) {
      const status = err.statusCode || 500;
      if (status >= 500) {
        console.error('[qingyu-server] 未捕获异常:', err);
      }
      return sendJson(res, status, { error: err.message || '服务器内部错误' });
    }
  });

  return {
    server,
    db,
    hooks,
    initializedAdmin,
    insertMessage,
    start() {
      return new Promise((resolve) => {
        server.listen(port, host, () => {
          console.log(`[青屿后端] 已启动：http://${host}:${port}`);
          console.log(`[青屿后端] 握手接口：GET /api/handshake（PUBLIC_URL=${process.env.PUBLIC_URL || '自动推导'}）`);
          if (initializedAdmin) {
            console.log('======================================================');
            console.log('[青屿后端] 首次启动已自动初始化管理员账号（请妥善保存并尽快修改密码）：');
            console.log(`  UID:  ${initializedAdmin.uid}`);
            console.log(`  密码: ${initializedAdmin.password}`);
            console.log('======================================================');
          }
          resolve();
        });
      });
    },
    close() {
      return new Promise((resolve) => {
        server.close(() => {
          db.close();
          resolve();
        });
      });
    },
  };
}

const isDirectRun =
  process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;

if (isDirectRun) {
  const app = createQingyuServer();
  app.start();
}
