import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

import {
  authenticateRequest,
  handleAdminCreateInvite,
  handleAdminDeleteInvite,
  handleAdminListInvites,
  handleChangePassword,
  handleGetMe,
  handleListDevices,
  handleLogin,
  handleLogout,
  handleRegister,
  handleRevokeDevice,
  handleUpdateProfile,
  handleUploadAvatar,
} from './src/auth.js';
import { AVATARS_DIR, DB_PATH, openDatabase, UPLOADS_DIR } from './src/db.js';
import { loadEnvFile } from './src/env.js';
import {
  acceptFriendRequest,
  deleteFriend,
  listFriends,
  rejectFriendRequest,
  searchUserByUid,
  sendFriendRequest,
} from './src/friends.js';
import { HandshakeHandler } from './src/handshake.js';
import { HttpError, readJsonBody, sendJson } from './src/http-utils.js';
import {
  handleAdminCreateBot,
  handleAdminDeleteBot,
  handleAdminIssueBotToken,
  handleAdminListBots,
  handleAdminUpdateBot,
  handleAdminUploadBotAvatar,
} from './src/admin_bots.js';
import { handleServeMedia, handleUploadMedia } from './src/media.js';
import { handleTranscribeMedia } from './src/transcribe.js';
import {
  appendMessage,
  fetchSince,
  revokeMessage,
  type AttachmentRef,
} from './src/messages.js';
import {
  addGroupMembers,
  createDmRoom,
  createGroupRoom,
  dissolveGroupRoom,
  listRoomMembers,
  listUserRooms,
  markRoomRead,
  removeGroupMember,
  transferGroupOwner,
  updateGroupMemberRole,
  updateGroupRoom,
  uploadGroupAvatar,
} from './src/rooms.js';
import { QingyuWsGateway } from './src/ws.js';

loadEnvFile();

function parseRegisterMode(raw: string | undefined): 'invite' | 'open' | 'closed' {
  const lower = (raw || 'invite').trim().toLowerCase();
  if (lower === 'open' || lower === 'closed') return lower;
  return 'invite';
}

export function createQingyuServer({
  port = Number(process.env.PORT || 3000),
  host = process.env.HOST || '0.0.0.0',
  serverName = (process.env.SERVER_NAME || '青屿').trim() || '青屿',
  publicUrl = (process.env.PUBLIC_URL || '').trim(),
  allowedOrigins = (process.env.ALLOWED_ORIGINS || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean),
  registerMode = parseRegisterMode(process.env.REGISTER_MODE),
  dbPath = DB_PATH,
  avatarsDir = AVATARS_DIR,
  uploadsDir = UPLOADS_DIR,
} = {}) {
  const dbCtx = openDatabase({ dbPath, avatarsDir, uploadsDir });
  const { db, initializedAdmin } = dbCtx;

  const handshake = new HandshakeHandler({
    serverName,
    port,
    publicUrl,
    allowedOrigins,
    registerMode,
  });

  let wsGateway: QingyuWsGateway;

  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
      const pathname = url.pathname;
      const method = (req.method || 'GET').toUpperCase();

      // ---- 1. 公开握手接口 ----
      if (method === 'GET' && pathname === '/api/handshake') {
        return handshake.handle(req, res);
      }

      // ---- 2. 头像静态访问 ----
      if (method === 'GET' && pathname.startsWith('/api/avatars/')) {
        const filename = decodeURIComponent(pathname.slice('/api/avatars/'.length));
        if (!/^[a-zA-Z0-9._-]+$/.test(filename)) {
          throw new HttpError(400, '非法文件名');
        }
        const filePath = path.join(avatarsDir, filename);
        if (!fs.existsSync(filePath)) {
          throw new HttpError(404, '头像不存在');
        }
        const ext = path.extname(filename).toLowerCase();
        const mime =
          ext === '.png' ? 'image/png' : ext === '.webp' ? 'image/webp' : 'image/jpeg';
        const data = fs.readFileSync(filePath);
        res.writeHead(200, {
          'Content-Type': mime,
          'Content-Length': data.length,
          'Cache-Control': 'public, max-age=86400',
        });
        res.end(data);
        return;
      }

      // ---- 3. 公开认证接口 ----
      if (method === 'POST' && pathname === '/api/auth/register') {
        const result = await handleRegister(db, req, registerMode);
        return sendJson(res, 201, result);
      }

      if (method === 'POST' && pathname === '/api/auth/login') {
        const result = await handleLogin(db, req);
        return sendJson(res, 200, result);
      }

      // ---- 以下所有接口均需要设备 Token 鉴权 ----
      const auth = authenticateRequest(db, req, url);

      // ---- 4. 账号、设备与资料 ----
      if (method === 'POST' && pathname === '/api/auth/logout') {
        const result = await handleLogout(db, auth);
        return sendJson(res, 200, result);
      }

      if (method === 'POST' && pathname === '/api/auth/password') {
        const result = await handleChangePassword(db, auth, req);
        wsGateway.disconnectUser(auth.uid, 'Password changed');
        return sendJson(res, 200, result);
      }

      if (method === 'GET' && pathname === '/api/devices') {
        return sendJson(res, 200, handleListDevices(db, auth));
      }

      const deviceMatch = pathname.match(/^\/api\/devices\/([^/]+)$/);
      if (method === 'DELETE' && deviceMatch) {
        const deviceId = decodeURIComponent(deviceMatch[1]);
        return sendJson(res, 200, await handleRevokeDevice(db, auth, deviceId));
      }

      if (method === 'GET' && (pathname === '/api/me' || pathname === '/api/profile')) {
        return sendJson(res, 200, handleGetMe(db, auth));
      }

      if (method === 'PATCH' && (pathname === '/api/me' || pathname === '/api/profile')) {
        const updated = await handleUpdateProfile(db, auth, req);
        wsGateway.broadcastProfileSync(updated);
        return sendJson(res, 200, updated);
      }

      if (
        method === 'POST' &&
        (pathname === '/api/me/avatar' || pathname === '/api/profile/avatar')
      ) {
        const updated = await handleUploadAvatar(db, auth, req, avatarsDir);
        wsGateway.broadcastProfileSync(updated);
        return sendJson(res, 200, updated);
      }

      // ---- 5. 管理员邀请码管理（仅 uid===10001 && role==='admin'，否则 404） ----
      if (method === 'POST' && pathname === '/api/admin/invites') {
        return sendJson(res, 201, await handleAdminCreateInvite(db, auth, req));
      }

      if (method === 'GET' && pathname === '/api/admin/invites') {
        return sendJson(res, 200, handleAdminListInvites(db, auth));
      }

      const adminInviteMatch = pathname.match(/^\/api\/admin\/invites\/([^/]+)$/);
      if (method === 'DELETE' && adminInviteMatch) {
        const code = decodeURIComponent(adminInviteMatch[1]);
        return sendJson(res, 200, await handleAdminDeleteInvite(db, auth, code));
      }

      // ---- 5.1 管理员 Bot 账号管理（仅 uid=10001 & role='admin'）----
      if (method === 'GET' && pathname === '/api/admin/bots') {
        return sendJson(res, 200, handleAdminListBots(db, auth));
      }

      if (method === 'POST' && pathname === '/api/admin/bots') {
        const body = await readJsonBody(req);
        return sendJson(res, 201, await handleAdminCreateBot(db, auth, body));
      }

      const adminBotMatch = pathname.match(/^\/api\/admin\/bots\/(\d+)$/);
      if (adminBotMatch) {
        const botUid = Number(adminBotMatch[1]);
        if (method === 'PATCH') {
          const body = await readJsonBody(req);
          const result = await handleAdminUpdateBot(db, auth, botUid, body);
          wsGateway.broadcastProfileSync(result.bot);
          return sendJson(res, 200, result);
        }
        if (method === 'DELETE') {
          return sendJson(res, 200, await handleAdminDeleteBot(db, auth, botUid));
        }
      }

      const adminBotAvatarMatch = pathname.match(/^\/api\/admin\/bots\/(\d+)\/avatar$/);
      if (method === 'POST' && adminBotAvatarMatch) {
        const botUid = Number(adminBotAvatarMatch[1]);
        const result = await handleAdminUploadBotAvatar(db, auth, botUid, req, avatarsDir);
        wsGateway.broadcastProfileSync(result.bot);
        return sendJson(res, 200, result);
      }

      const adminBotTokenMatch = pathname.match(/^\/api\/admin\/bots\/(\d+)\/token$/);
      if (method === 'POST' && adminBotTokenMatch) {
        const botUid = Number(adminBotTokenMatch[1]);
        const body = await readJsonBody(req);
        return sendJson(res, 201, await handleAdminIssueBotToken(db, auth, botUid, body));
      }

      // ---- 6. 用户搜索与好友 ----
      if (method === 'GET' && pathname === '/api/users/search') {
        const uidParam = url.searchParams.get('uid') || '';
        return sendJson(res, 200, searchUserByUid(db, auth.uid, uidParam, auth.role));
      }

      if (method === 'GET' && pathname === '/api/friends') {
        return sendJson(res, 200, listFriends(db, auth.uid));
      }

      if (method === 'POST' && pathname === '/api/friends/request') {
        const body = await readJsonBody(req);
        const targetUid = Number(body.target_uid);
        const note = String(body.note ?? '');
        const result = await sendFriendRequest(db, auth.uid, targetUid, note, auth.role);
        return sendJson(res, 200, result);
      }

      if (method === 'POST' && pathname === '/api/friends/accept') {
        const body = await readJsonBody(req);
        const requestId = body.request_id ? String(body.request_id) : undefined;
        const requesterUid = body.requester_uid !== undefined ? Number(body.requester_uid) : undefined;
        const result = await acceptFriendRequest(db, auth.uid, { requestId, requesterUid });
        return sendJson(res, 200, result);
      }

      if (method === 'POST' && pathname === '/api/friends/reject') {
        const body = await readJsonBody(req);
        const requestId = String(body.request_id ?? '');
        const result = await rejectFriendRequest(db, auth.uid, requestId);
        return sendJson(res, 200, result);
      }

      const friendDeleteMatch = pathname.match(/^\/api\/friends\/(\d+)$/);
      if (method === 'DELETE' && friendDeleteMatch) {
        const targetUid = Number(friendDeleteMatch[1]);
        const result = await deleteFriend(db, auth.uid, targetUid);
        return sendJson(res, 200, result);
      }

      // ---- 7. 会话（Rooms）----
      if (method === 'GET' && pathname === '/api/rooms') {
        return sendJson(res, 200, listUserRooms(db, auth.uid, avatarsDir));
      }

      if (method === 'POST' && pathname === '/api/rooms/dm') {
        const body = await readJsonBody(req);
        const targetUid = Number(body.target_uid);
        const result = await createDmRoom(db, auth.uid, targetUid, auth.role);
        return sendJson(res, result.created ? 201 : 200, result);
      }

      if (method === 'POST' && pathname === '/api/rooms/group') {
        const body = await readJsonBody(req);
        const title = String(body.title ?? '');
        const memberUids = Array.isArray(body.member_uids) ? body.member_uids : [];
        const result = await createGroupRoom(db, auth.uid, title, memberUids, auth.role);
        return sendJson(res, 201, result);
      }

      const roomReadMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/read$/);
      if (method === 'POST' && roomReadMatch) {
        const roomId = decodeURIComponent(roomReadMatch[1]);
        const body = await readJsonBody(req);
        const readSeq = Number(body.read_seq);
        const synced = await markRoomRead(db, roomId, auth.uid, readSeq);
        wsGateway.broadcastReadSync(synced);
        return sendJson(res, 200, { ok: true, ...synced });
      }

      const roomMembersMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/members$/);
      if (roomMembersMatch) {
        const roomId = decodeURIComponent(roomMembersMatch[1]);
        if (method === 'GET') {
          return sendJson(res, 200, listRoomMembers(db, roomId, auth.uid));
        }
        if (method === 'POST') {
          const body = await readJsonBody(req);
          const memberUids = Array.isArray(body.member_uids) ? body.member_uids : [];
          return sendJson(
            res,
            200,
            await addGroupMembers(db, roomId, auth.uid, memberUids, auth.role),
          );
        }
      }

      const roomMemberDeleteMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/members\/(\d+)$/);
      if (roomMemberDeleteMatch) {
        const roomId = decodeURIComponent(roomMemberDeleteMatch[1]);
        const targetUid = Number(roomMemberDeleteMatch[2]);
        if (method === 'DELETE') {
          return sendJson(
            res,
            200,
            await removeGroupMember(db, roomId, auth.uid, targetUid, avatarsDir),
          );
        }
        if (method === 'PATCH') {
          const body = await readJsonBody(req);
          const role = String(body.role ?? '');
          return sendJson(
            res,
            200,
            await updateGroupMemberRole(db, roomId, auth.uid, targetUid, role),
          );
        }
      }

      const roomAvatarMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/avatar$/);
      if (method === 'POST' && roomAvatarMatch) {
        const roomId = decodeURIComponent(roomAvatarMatch[1]);
        const result = await uploadGroupAvatar(db, roomId, auth.uid, req, avatarsDir);
        wsGateway.broadcastRoom(roomId, {
          type: 'room.updated',
          room_id: roomId,
          avatar_url: result.avatar_url,
        });
        return sendJson(res, 200, result);
      }

      const roomTransferMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/transfer$/);
      if (method === 'POST' && roomTransferMatch) {
        const roomId = decodeURIComponent(roomTransferMatch[1]);
        const body = await readJsonBody(req);
        const targetUid = Number(body.target_uid);
        return sendJson(res, 200, await transferGroupOwner(db, roomId, auth.uid, targetUid));
      }

      const roomItemMatch = pathname.match(/^\/api\/rooms\/([^/]+)$/);
      if (roomItemMatch) {
        const roomId = decodeURIComponent(roomItemMatch[1]);
        if (method === 'PATCH') {
          const body = await readJsonBody(req);
          const title = String(body.title ?? '');
          const updated = await updateGroupRoom(db, roomId, auth.uid, title);
          wsGateway.broadcastRoom(roomId, {
            type: 'room.updated',
            room_id: roomId,
            title: updated.title,
          });
          return sendJson(res, 200, updated);
        }
        if (method === 'DELETE') {
          return sendJson(res, 200, await dissolveGroupRoom(db, roomId, auth.uid, avatarsDir));
        }
      }

      // ---- 8. 消息（幂等写入、增量拉取、撤回）----
      const roomMessagesMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/messages$/);
      if (roomMessagesMatch) {
        const roomId = decodeURIComponent(roomMessagesMatch[1]);

        if (method === 'GET') {
          const sinceSeq = Number(url.searchParams.get('since_seq') || 0);
          const limit = Number(url.searchParams.get('limit') || 100);
          return sendJson(res, 200, fetchSince(db, roomId, auth.uid, sinceSeq, limit));
        }

        if (method === 'POST') {
          const body = await readJsonBody(req);
          const clientMsgId = String(body.client_msg_id ?? '');
          const text = String(body.text ?? '');
          const replyToId = body.reply_to_id ? String(body.reply_to_id) : null;
          const attachments = Array.isArray(body.attachments)
            ? (body.attachments as AttachmentRef[])
            : [];

          const result = await appendMessage(db, {
            roomId,
            senderUid: auth.uid,
            clientMsgId,
            replyToId,
            text,
            attachments,
          });

          if (!result.duplicated) {
            wsGateway.broadcastNewMessage(roomId, result.message);
          }

          return sendJson(res, result.duplicated ? 200 : 201, {
            ok: true,
            seq: result.seq,
            duplicated: result.duplicated,
            message: result.message,
          });
        }
      }

      const revokeMatch = pathname.match(/^\/api\/rooms\/([^/]+)\/messages\/([^/]+)\/revoke$/);
      if (method === 'POST' && revokeMatch) {
        const roomId = decodeURIComponent(revokeMatch[1]);
        const msgIdOrSeq = decodeURIComponent(revokeMatch[2]);
        const target = /^\d+$/.test(msgIdOrSeq)
          ? { seq: Number(msgIdOrSeq) }
          : { msgId: msgIdOrSeq };

        const revoked = await revokeMessage(db, roomId, auth.uid, target);
        wsGateway.broadcastMessageRevoke(revoked);
        return sendJson(res, 200, { ok: true, ...revoked });
      }

      // ---- 9. 富媒体（上传与鉴权访问）----
      if (method === 'POST' && pathname === '/api/media') {
        const uploaded = await handleUploadMedia(db, auth, req, url, uploadsDir);
        return sendJson(res, 201, uploaded);
      }

      const mediaGetMatch = pathname.match(/^\/api\/media\/([^/]+)$/);
      if (method === 'GET' && mediaGetMatch) {
        const mediaId = decodeURIComponent(mediaGetMatch[1]);
        return handleServeMedia(db, mediaId, uploadsDir, res);
      }

      if (method === 'POST' && pathname === '/api/transcribe') {
        const body = await readJsonBody(req);
        const result = await handleTranscribeMedia(db, uploadsDir, body);
        return sendJson(res, 200, result);
      }

      throw new HttpError(404, 'Not Found');
    } catch (err) {
      if (err instanceof HttpError) {
        return sendJson(res, err.statusCode, { ok: false, error: err.message });
      }
      console.error('[qingyu-server] 未捕获异常:', err);
      return sendJson(res, 500, { ok: false, error: '服务器内部错误' });
    }
  });

  wsGateway = new QingyuWsGateway(server, db);

  return {
    server,
    db,
    wsGateway,
    initializedAdmin,
    start(): Promise<void> {
      return new Promise((resolve) => {
        server.listen(port, host, () => {
          console.log(`[青屿后端 v2.3] HTTP/WS 已启动：http://${host}:${port}`);
          console.log(
            `[青屿后端 v2.3] 握手接口：GET /api/handshake（PUBLIC_URL=${publicUrl || '自动推导'}）`,
          );
          if (initializedAdmin) {
            console.log('======================================================');
            console.log('[青屿后端 v2.3] 首次启动已初始化管理员账号（请妥善保存并尽快改密）：');
            console.log(`  UID:  ${initializedAdmin.uid}`);
            console.log(`  密码: ${initializedAdmin.password}`);
            console.log('======================================================');
          }
          resolve();
        });
      });
    },
    close(): Promise<void> {
      return new Promise((resolve) => {
        wsGateway.close();
        server.close(() => {
          db.close();
          resolve();
        });
      });
    },
  };
}

const isDirectRun =
  Boolean(process.argv[1]) && import.meta.url === pathToFileURL(process.argv[1]).href;

if (isDirectRun) {
  const app = createQingyuServer();
  void app.start();
}
