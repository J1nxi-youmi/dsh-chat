# 青屿 IM v2.3 服务端接口文档（`server/API.md`）

本文档供 **Windows (Electron)**、**Android (Flutter)** 及 **DSH Bot (`90001`)** 严格照表对接。

- **鉴权方式**：除标注「公开」的接口外，均需在请求头携带 `Authorization: Bearer <token>`（`GET /api/media/:id` 亦支持 `?token=<token>`）。
- **错误响应格式**：`{ "ok": false, "error": "错误描述" }`，配对应 HTTP 状态码（`400/401/403/404/409/413/429/500`）。

---

## 一、握手（公开）

### `GET /api/handshake`
- 限流：按 IP 每分钟 30 次（超限返回 `429`）。
- 响应 `200`：
```json
{
  "ok": true,
  "server_name": "青屿",
  "proto": 1,
  "min_client": 1,
  "api": "https://qy.example.com",
  "ws": "wss://qy.example.com/ws",
  "register": "invite"
}
```

---

## 二、认证、设备与个人资料

| 方法与路径 | 说明 | 请求体 / 参数 | 响应核心字段 |
|---|---|---|---|
| `POST /api/auth/register` | 公开；邀请码单事务注册（分配人类号段 `10001~89999`） | `{ "nickname", "password", "invite_code", "platform?", "device_name?" }` | `201`: `{ "ok": true, "uid", "token", "device_id", "user" }` |
| `POST /api/auth/login` | 公开；UID + 密码登录并签发设备 token | `{ "uid", "password", "platform?", "device_name?" }` | `200`: `{ "ok": true, "uid", "token", "device_id", "user" }` |
| `POST /api/auth/logout` | 吊销当前设备 token | 无 | `200`: `{ "ok": true }` |
| `POST /api/auth/password` | 修改密码（**失效该账号全部旧设备 token 并断开 WS**） | `{ "old_password", "new_password" }` | `200`: `{ "ok": true, "message" }` |
| `GET /api/devices` | 列出当前账号在线/已登录设备 | 无 | `200`: `{ "items": [{ "id", "platform", "device_name", "last_seen_at", "current" }] }` |
| `DELETE /api/devices/:id` | 吊销指定设备 token | 路径 `:id` | `200`: `{ "ok": true }` |
| `GET /api/me`（别名 `/api/profile`） | 获取当前用户资料 | 无 | `200`: `{ "uid", "role", "nickname", "avatar_url", "created_at" }` |
| `PATCH /api/me`（别名 `/api/profile`） | 修改昵称（1~32 字符） | `{ "nickname" }` | `200`: 同上用户资料 |
| `POST /api/me/avatar`（别名 `/api/profile/avatar`） | 上传头像（≤ 2MB，jpg/png/webp，支持 raw 或 multipart） | 图片二进制或表单文件 | `200`: 更新后的用户资料（含 `avatar_url: "/api/avatars/..."`） |
| `GET /api/avatars/:filename` | 公开；读取用户头像静态文件 | 路径 `:filename` | `200`: 图片二进制 |

---

## 三、管理员邀请码（仅 `uid === 10001 && role === 'admin'`，否则返回 `404`）

| 方法与路径 | 说明 | 请求体 / 参数 | 响应核心字段 |
|---|---|---|---|
| `POST /api/admin/invites` | 生成邀请码 | `{ "expires_in_hours?": 72 }` | `201`: `{ "ok": true, "code", "created_by", "used_by", "expires_at", "created_at" }` |
| `GET /api/admin/invites` | 查看所有邀请码 | 无 | `200`: `{ "items": [{ "code", "created_by", "used_by", "expires_at", "created_at", "status" }] }` |
| `DELETE /api/admin/invites/:code` | 作废未使用的邀请码 | 路径 `:code` | `200`: `{ "ok": true }` |
| `GET /api/admin/bots` | 列出所有 Bot 账号 | 无 | `200`: `{ "items": [{ "uid", "role", "nickname", "avatar_url", "created_at", "device_count" }] }` |
| `POST /api/admin/bots` | 创建新 Bot（自动分配 `90001+` 并签发首个 Token） | `{ "nickname", "password?" }` | `201`: `{ "ok": true, "bot", "password", "device_id", "token" }` |
| `PATCH /api/admin/bots/:uid` | 修改 Bot 昵称 | `{ "nickname" }` | `200`: `{ "ok": true, "bot" }` |
| `POST /api/admin/bots/:uid/avatar` | 上传/更换 Bot 头像（≤ 2MB，jpg/png/webp） | 图片二进制或 multipart | `200`: `{ "ok": true, "bot" }` |
| `POST /api/admin/bots/:uid/token` | 为指定 Bot 补签接入 Token | `{ "device_name?" }` | `201`: `{ "ok": true, "uid", "device_id", "token" }` |
| `DELETE /api/admin/bots/:uid` | 删除 Bot 账号及其设备 Token | 路径 `:uid` | `200`: `{ "ok": true, "uid" }` |

---

## 四、用户搜索与好友

| 方法与路径 | 说明 | 请求体 / 参数 | 响应核心字段 |
|---|---|---|---|
| `GET /api/users/search?uid=10002` | 按 UID 精确搜索用户 | Query `uid` | `200`: `{ "user": { "uid", "role", "nickname", "avatar_url", "created_at", "friendship_status" } \| null }` |
| `POST /api/friends/request` | 发送好友申请（若对方已申请则自动互加并建私聊） | `{ "target_uid", "note?" }` | `200`: `{ "ok": true, "id", "status", "room_id" }` |
| `POST /api/friends/accept` | 同意好友申请并自动创建 `dm:<u1>_<u2>` | `{ "request_id" }` 或 `{ "requester_uid" }` | `200`: `{ "ok": true, "id", "status": "accepted", "room_id" }` |
| `POST /api/friends/reject` | 拒绝好友申请 | `{ "request_id" }` | `200`: `{ "ok": true, "id", "status": "rejected" }` |
| `GET /api/friends` | 获取好友列表与待处理申请 | 无 | `200`: `{ "friends": [...], "incoming_requests": [...], "outgoing_requests": [...] }` |

---

## 五、会话、消息与已读同步

| 方法与路径 | 说明 | 请求体 / 参数 | 响应核心字段 |
|---|---|---|---|
| `GET /api/rooms` | 获取当前用户的会话列表（含未读数与最后一条预览） | 无 | `200`: `{ "items": [{ "id", "type", "title", "avatar_url", "peer_uid", "my_role", "last_seq", "read_seq", "unread_count", "last_message", "updated_at" }] }` |
| `POST /api/rooms/dm` | 创建或获取私聊 `dm:<u1>_<u2>` | `{ "target_uid" }` | `200/201`: `{ "id", "type": "dm", "created" }` |
| `POST /api/rooms/group` | 创建群聊 `group:<gid>`（GID 从 `100001` 起） | `{ "title", "member_uids?": [10002] }` | `201`: `{ "id", "gid", "type": "group", "title", "member_uids" }` |
| `GET /api/rooms/:roomId/members` | 获取会话/群聊成员列表 | 无 | `200`: `{ "room_id", "type", "title", "items": [{ "uid", "nickname", "avatar_url", "user_role", "role", "joined_at" }] }` |
| `POST /api/rooms/:roomId/members` | 向已有群聊添加成员 | `{ "member_uids": [10002, 90001] }` | `200`: `{ "ok": true, "room_id", "added_uids", "items": [...] }` |
| `DELETE /api/rooms/:roomId/members/:uid` | 群主移出成员或成员主动退群 | 路径 `:uid` | `200`: `{ "ok": true, "room_id", "removed_uid" }` |
| `POST /api/rooms/:roomId/read` | 推进已读游标并 WS 广播 `read.sync` | `{ "read_seq" }` | `200`: `{ "ok": true, "room_id", "uid", "read_seq" }` |
| `POST /api/rooms/:roomId/messages` | 幂等写入消息（`client_msg_id` 必填），自动广播 `msg.new` | `{ "client_msg_id", "text", "reply_to_id?", "attachments?": [{ "id", "kind" }] }` | `201`（重发幂等返回 `200`）: `{ "ok": true, "seq", "duplicated", "message" }` |
| `GET /api/rooms/:roomId/messages` | `fetchSince` 增量拉取 | Query `since_seq=0&limit=100` | `200`: `{ "items": [MessageDTO], "has_more": boolean }` |
| `POST /api/rooms/:roomId/messages/:idOrSeq/revoke` | 撤回消息（写 `deleted_at`，不破坏 `seq` 连续性，广播 `msg.revoke`） | 路径支持 `msgId` 或 `seq` | `200`: `{ "ok": true, "id", "room_id", "seq", "deleted_at", "revoked_by" }` |

`MessageDTO` 结构：
```json
{
  "id": "msg_...",
  "room_id": "dm:10001_90001",
  "seq": 1,
  "sender_uid": 10001,
  "sender_nickname": "管理员",
  "sender_avatar_url": "/api/avatars/10001_1700000000.png",
  "client_msg_id": "uuid-or-bot-reply-id",
  "reply_to_id": null,
  "text": "你好",
  "attachments": [{ "id": "med_...", "kind": "image" }],
  "created_at": 1700000000000,
  "edited_at": null,
  "deleted_at": null,
  "revoked": false
}
```

---

## 六、富媒体（`server/data/uploads/`，sha256 去重 + `ref_count`）

| 方法与路径 | 说明 | 请求体 / 参数 | 响应核心字段 |
|---|---|---|---|
| `POST /api/media?kind=image&name=a.png&duration=0` | 上传附件（`image` ≤ 10MB，`voice`/`file`/`video` ≤ 20MB，支持 raw 或 multipart） | 二进制或表单文件 | `201`: `{ "ok": true, "id", "sha256", "kind", "name", "mime", "size", "duration", "url": "/api/media/<id>", "created_at" }` |
| `GET /api/media/:id` | 鉴权下载/预览附件（支持 Header Token 或 `?token=`） | 路径 `:id` | `200`: 文件二进制流 |
| `POST /api/transcribe` | 鉴权语音转文字（需配置 `STT_API_URL` 或 `ASR_COMMAND`） | `{ "id": "med_..." }` | `200`: `{ "ok": true, "id", "text" }` |

---

## 七、WebSocket 网关（`/ws`）

### 1. 连接与首帧鉴权（10 秒超时）
- 客户端发送：`{ "type": "auth", "token": "qy_..." }`
- 服务端成功：`{ "type": "auth.ok", "uid": 10001, "role": "admin", "device_id": "dev_..." }`
- 服务端失败：`{ "type": "auth.error", "error": "..." }` 并断开（`4001`）

### 2. 心跳
- 客户端发送：`{ "type": "ping" }`
- 服务端回复：`{ "type": "pong", "ts": 1700000000000 }`

### 3. 客户端 / Bot 上行事件
- 发消息：`{ "type": "msg.send", "room_id": "dm:10001_90001", "client_msg_id": "bot:msg_1", "text": "收到", "reply_to_id": "msg_1", "attachments": [] }`
  - 服务端回执：`{ "type": "msg.ack", "client_msg_id": "...", "room_id": "...", "id": "...", "seq": 2, "duplicated": false }`
- 同步已读：`{ "type": "read.sync", "room_id": "dm:10001_90001", "read_seq": 2 }`

### 4. 服务端下行广播事件
- 新消息：`{ "type": "msg.new", "room_id": "dm:10001_90001", "message": { ...MessageDTO } }`
- 撤回：`{ "type": "msg.revoke", "room_id": "dm:10001_90001", "id": "msg_...", "seq": 2, "deleted_at": 1700000000000, "revoked_by": 10001 }`
- 多端已读同步：`{ "type": "read.sync", "room_id": "dm:10001_90001", "uid": 10001, "read_seq": 2 }`
- 多端资料同步（头像/昵称变更）：`{ "type": "profile.sync", "user": { "uid": 10001, "role": "admin", "nickname": "新昵称", "avatar_url": "/api/avatars/...", "created_at": 1700000000000 } }`
