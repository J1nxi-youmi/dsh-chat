# dsh-plugin-chat（青屿 v2.3 DSH Bot 接入插件）

轻量级 DSH 插件：**不再承担独立聊天后端或网页端**，专注将 DSH 作为 Bot 接入自托管的 **青屿（Qingyu IM v2.3）服务端**。

## 核心能力

- **原生 WebSocket 接入（`/ws`）**：首帧 `auth` 鉴权、25 秒心跳、断线指数退避自动重连；
- **白名单与上下文隔离**：白名单用户按房间隔离（`qingyu:owner:<roomId>`），非白名单按人+房间隔离（`qingyu:<roomId>:<uid>`），私聊与群聊互不串味；
- **严格幂等防重发**：回复消息携带确定性 `client_msg_id = bot:<msg.id>`，断线重连绝不重复刷屏；
- **语音消息自动理解**：收到纯语音消息时自动调用青屿服务端 `POST /api/transcribe` 转写后再交给 DSH 回答；
- **内置 DSH 会话桥**：仅监听本机回环 `127.0.0.1`，不对外暴露多余端口。

## 快速配置

1. 用管理员账号 `10001` 登录青屿客户端，进入 **设置 → Bot**，创建 Bot 账号并复制一次性接入 `TOKEN`；
2. 将本插件安装到 DSH，并在插件设置（或 `cordis.patch.yml`）中填写：

| 配置项 | 说明 |
|---|---|
| `qingyuServerUrl` | 青屿服务端地址，例如 `https://qy.j1nxidsh.top` |
| `qingyuBotToken` | 青屿 Bot Token（也可留空改为设置环境变量 `QINGYU_BOT_TOKEN`） |
| `qingyuWhitelist` | 白名单 UID，逗号分隔（默认 `10001`） |
| `qingyuGroupReplyMode` | 群聊触发策略：`mention`（提及昵称或 `@UID` 时回复）/ `all`（全部回复） |
| `mode` / `tools` | `chat`（纯对话）或 `agent`（真实 DSH 会话 + 可选工具） |

3. 保存并重载插件，日志出现 `[qingyu-bot] 已连接青屿 v2.3 服务端` 即上线成功。
