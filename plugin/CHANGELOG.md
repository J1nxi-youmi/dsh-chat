# 插件 CHANGELOG

`dsh-plugin-chat` 的改动记在这里。插件有自己的版本号（`plugin/package.json` 的 `version`），
和 App 的构建号互不影响：改 `plugin/**` 只会触发 `.github/workflows/plugin.yml`，
出一个 `plugin-v<版本>` 的 Release，不会重新构建 App，也不会动 App 的版本号。

## v0.5.1（2026-12-16）

- **内置非白名单工具白名单防线与 `agent-id` 直连会话（不再需要手动打本地补丁）**：
  - 新增配置项 `nonWhitelistTools`（默认 `web_search,web_fetch`），非白名单好友（如 `10003`）绝不会进入主人的全权限绑定会话，自动隔离到受限工具会话，内置桥 `StarlitBridge` 强制 `restrict({ deny })` 仅保留白名单内的只读工具
  - 房间绑定同时支持 `sessionId` 与 `agent-id` 直连（设置页绑定输入框可直接选会话或手填 `agent-id`），且出站双向同步与群回复门槛自动对齐真实会话 ID

## v0.5.0（2026-12-16）

- **全面升级为全功能双向青屿互通插件（完整移植 `dsh-qq-link` 互动机制并原生对接青屿 v2.3）**：
  - **独立 DSH 设置面板（`lib/client.js`）**：在 DSH 设置侧栏新增「青屿 IM」（总览 / 绑定 / 消息与媒体 / 群聊与门槛 / 日志），配置持久化到 `~/.dsh/qingyu-bridge-config.json`，重装升级插件不丢配置
  - **多房间 ↔ DSH 已有会话绑定 + 真正双向互通**：通过 `ctx.on('session/event')` 监听 `turn/end` 将 DSH 轮次输出自动发回对应青屿房间，支持总开关、试运行模式、唤醒尾巴、一键测试发送与 `/dsh-qingyu-bridge/*` 鉴权控制接口
  - **双向图文、原图落盘、Markdown 贴纸与表情映射**：青屿收图原图落盘 `~/.dsh/qingyu-bridge-inbox/`（保 GIF 动图）并经 `attachments.admitPromptContent` 喂给多模态模型；AI 回复中的图片、`![贴纸](path)` 与 `[表情: 名称]` 自动上传 `/api/media` 发回青屿
  - **群聊智能交互**：新增「被点名后接着听几句」按群独立窗口、群聊回复门槛工具 `qingyu_reply_gate`（判定不接时下一 tick 调 `agent.cancel` 真停轮省 Token）、连发攒批合并、运行中排队补投、卡死看门狗与本地 ASR 语音转写兜底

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
