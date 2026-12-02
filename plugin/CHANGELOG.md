# 插件 CHANGELOG

`dsh-plugin-chat` 的改动记在这里。插件有自己的版本号（`plugin/package.json` 的 `version`），
和 App 的构建号互不影响：改 `plugin/**` 只会触发 `.github/workflows/plugin.yml`，
出一个 `plugin-v<版本>` 的 Release，不会重新构建 App，也不会动 App 的版本号。

## v0.4.0（2026-12-02）

- **彻底精简为纯青屿 v2.3 DSH Bot 接入插件**：
  - 移除不再需要的旧版聊天后端（`server.mjs`）、网页端与旧中转服务（`relay/`），不再监听对外 8792 端口
  - 仅保留内置本机回环 `StarlitBridge` 与 `QingyuBotAdapter`，专注通过 WebSocket 接入自托管青屿 v2.3 服务端
  - 精简 DSH 插件设置页，仅保留青屿服务器地址、Bot Token、白名单、群聊触发策略与 DSH 会话模式

## v0.3.0（2026-12-02）

- **原生适配青屿 IM v2.3 服务端 Bot 接入（`lib/qingyu-bot.js`）**：
  - 在 DSH 插件设置页新增 `qingyuServerUrl`、`qingyuBotToken`（支持留空自动读取环境变量 `QINGYU_BOT_TOKEN`）、`qingyuWhitelist`、`qingyuGroupReplyMode` 配置项
  - 支持 `/ws` 首帧 `auth` 鉴权、25 秒心跳与断线退避重连，收到 `msg.new` 直接通过插件内置 `StarlitBridge` 调用 DSH 对话
  - 严格按 v2.3 规范做会话隔离（白名单 `qingyu:owner:${roomId}` / 非白名单 `qingyu:${roomId}:${senderUid}`）与幂等回发（`client_msg_id: bot:${msg.id}`）
  - 收到语音消息自动尝试调 `/api/transcribe` 转文字后再交给 DSH 回复

## v0.2.8（2026-11-14）

- 补齐插件在 DSH 插件页上的「门面」：`locale/zh.json`、`locale/en.json` 的标题和描述，图标走 `public/icon.svg`（`exports["./icon"]`），没有 `meta.detail` 时介绍页用 README
- 新增 `plugin/test/metadata.test.mjs`（`pnpm test:metadata`）
