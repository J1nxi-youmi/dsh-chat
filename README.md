# 青屿（Qingyu IM）

自托管私有即时通讯系统（v2.4 全栈架构）：**独立 Node.js 22+ 权威服务端** + **Android（Flutter）手机端** + **Windows（Electron）桌面端** + **DSH 双向互通插件**。

- **完全私有化**：客户端不硬编码域名，首次启动输入自有域名完成同源握手（`GET /api/handshake`），本地缓存与凭证按域名严格隔离；已登录后冷启动直接秒进首页。
- **零 C++ 原生编译依赖**：服务端基于 Node.js 22+ 原生 `node:sqlite` + 串行写队列 + `BEGIN IMMEDIATE` 事务，单机部署开箱即用。
- **人与人 / 人与 AI 解耦**：DSH 作为普通 Bot 账号（`90001+` 号段）通过 WebSocket 接入；Bot 默认私有化受权管理，离线不影响人与人正常聊天。

---

## 界面预览

### 独立服务器连接与登录小窗（`540 × 620`）
![青屿独立登录与握手小窗](docs/screenshots/v23-login.jpg)

### Windows 三栏主界面（纵向导航 + 表情包 + 附件预览 + 右键菜单）
![青屿三栏桌面端主界面](docs/screenshots/v23-desktop.jpg)

### 应用内图片全屏灯箱 & 设置 / 一键静默更新页
![青屿图片灯箱与设置更新页](docs/screenshots/v23-lightbox-settings.jpg)

---

## 核心功能

### Android 手机端（Flutter · 海雾青屿）
- **冷启动免登录秒进**：持久化上次服务器快照与登录态，打开 App 首帧直进消息页，后台静默校验凭证；仅在改密或 Token 被吊销（`401`）时退回登录页，断网离线照常浏览缓存并在恢复网络后自动重连。
- **海雾青屿双色板与现代布局**：统一深/浅两套色板（品牌青 `#0D7A78`），顶栏头像 + 昵称与在线状态，右上角微信风「`+`」紧凑下拉气泡（发起群聊 / 添加朋友），无缝画布圆角卡片与底部悬浮同心胶囊三 Tab（消息 / 联系人 / 我的）。
- **本地优先与流畅聊天**：
  - 会话列表与消息记录按 `host | uid | roomId` 隔离缓存，进会话秒开；
  - 文本/文件乐观上屏，大文件上传挂载全局发件箱（退出会话不丢上传进度，返回自动衔接）；
  - 倒序防回弹滚动（上滑浏览历史时来新消息绝不强行滚底，右下角浮出 `↓ N` 回底胶囊）；
  - 完整 Markdown 渲染（加粗/斜体/列表/引用/链接/行内代码/代码块一键复制）与跨天/5 分钟间隔时间胶囊；
  - **群聊 `@` 选人浮层**：输入 `@` 自动在输入框上方弹出成员列表（Bot 置顶、支持按昵称/UID 实时筛选），亦支持长按消息头像快速 `@`；
  - 语音按住说话（上滑取消）+ 波形语音气泡 + 一键转文字，表情面板支持常用 Emoji / 最近 / 我的表情与搜索，图片支持全屏缩放预览、长按复制与系统保存。
- **完整资料卡与群聊管理**：
  - 全屏资料卡：高清头像点击全屏查看、一键复制 UID、发消息、添加好友与删除好友；
  - 联系人三 Tab（`好友 | 群聊 | 机器人`），其中「机器人」仅展示已建立好友关系的 Bot；
  - 全屏群详情页：成员网格（群主 / 管理员 / BOT 徽章）、勾选好友或输入 UID 邀请入群、移出成员、修改群名称、复制 GID、设置/取消管理员、转让群主、退出群聊（群主退群自动顺延转让或自动解散）与群主解散群聊。
- **应用内流式更新与管理入口**：
  - 「我的」页静默检测新版，发现新版本时「关于与更新」显示红点与新版本号；更新页采用双栏版本对比卡，严格过滤插件 Release，无更新时更新按钮置灰不可点，有更新时支持应用内实时进度条流式下载、随时取消并直接拉起系统安装器；
  - 管理员 `10001` 内置邀请码管理与 Bot 账号管理（创建 / 改名 / 换头像 / 签发 Token / 删除）。

### Windows 桌面端（Electron）
- **独立登录小窗 & 三栏主界面**：未登录阶段为 `540 × 620` 独立居中窗口，登录后自动展开为三栏布局（最左侧纵向「消息 / 联系人 / 设置」导航栏）；
- **原生渲染与虚拟列表**：采用 `Microsoft YaHei UI` 系统次像素渲染（跟随系统/手动浅深色切换），`@tanstack/react-virtual` 虚拟列表 + 按 `host` 隔离本地缓存 0ms 首屏秒开；
- **完整富媒体与交互**：窗口拖拽上传 & `Ctrl + V` 粘贴进入待发送预览栏、图片应用内全屏灯箱（缩放/另存为/ESC）、自定义表情包面板、语音录制/播放与一键转文字、消息与会话右键菜单、`Ctrl + K` 快捷搜索；
- **桌面常驻与一键静默更新**：支持关闭窗口最小化到系统托盘后台收消息与原生桌面通知；内置「更新」页流式下载安装包、SHA256 校验、静默覆盖安装并自动重启；
- **管理员图形化管理**：管理员 `10001` 可直接在客户端管理邀请码与 Bot 账号。

### DSH 双向互通插件（`plugin/` v0.5.1）
- 独立 DSH Web 设置面板（**设置 → 青屿 IM**），支持总览、会话绑定、消息与媒体、群聊与门槛、实时日志五大分页；
- 支持多房间直连已有 DSH 会话（`sessionId` / `agent-id`）、DSH ↔ 青屿双向图文/贴纸/表情实时同步、群聊点名后「接着听」窗口、回复门槛（`qingyu_reply_gate` + `agent.cancel()` 真停轮）、连发攒批、运行中排队补投、卡死看门狗与双通道语音转写；
- 内置非白名单工具权限防线（默认仅放行只读工具如 `web_search`，非白名单成员不会穿透到高权限绑定会话）。详见 [plugin/README.md](plugin/README.md)。

---

## 规格与限制说明

| 类别 | 当前规格 / 限制 | 说明 |
| --- | --- | --- |
| **账号号段** | 管理员 `10001` · 普通用户 `10001–89999` · Bot `90001+` | 首个初始化账号固定为管理员 `10001` |
| **群聊号段** | 群 ID（GID）`100001+` | 内部房间标识为 `grp:<gid>` |
| **Bot 权限策略** | 默认私有化，仅管理员 `10001` 可检索、添加与拉群 | 新用户注册不再自动创建 Bot 会话；Bot 资料变更仅推送给已加好友的用户，不向全服广播 |
| **普通文件上限** | **单文件最大 100 MB** | 服务端与客户端双端校验，兼容 Cloudflare Tunnel 免费版 100 MB 单请求限制；客户端按体积动态给 60~600 秒上传超时 |
| **聊天图片上限** | **单张最大 10 MB** | 支持 JPG / PNG / WebP / GIF（GIF 动图在插件侧原样保留） |
| **头像上限** | **单张最大 10 MB**（个人头像 & Bot 头像） | 仅支持 JPG / PNG / WebP；客户端动态给 60~180 秒上传超时 |
| **语音消息** | 按住说话，不足 1 秒不发送 | 语音转文字需服务端开启本地 ASR 或配置 `STT_API_URL` |
| **密码长度** | 最少 6 位 | 修改密码后自动吊销该账号下所有设备的旧 Token，需重新登录 |
| **网络与协议** | 正式版客户端强制 HTTPS / WSS 同源握手 | Debug 模式允许连接 `localhost` / `127.0.0.1` |
| **支持平台** | **Android**（Flutter APK）+ **Windows**（Electron x64）+ **Linux 服务端**（Node 22+） | 不支持 iOS / macOS / Bark / WebPush |
| **构建与发布隔离** | App（`latest-build`）与插件（`plugin-latest`）分开构建 | 两者均只保留最新构建产物；改 App 不触发插件构建，改插件不触发 App 构建，改服务端或文档不触发任何打包 |

---

## 仓库结构

```text
.
├── server/                 # Node.js 22+ TypeScript 权威服务端（HTTP + WS + SQLite + 本地语音转文字）
│   ├── src/                # 握手、认证、设备、管理员 Bot/邀请码、好友、会话、群成员、消息、富媒体、转写
│   ├── scripts/            # 云端本地语音转文字（sherpa-onnx + SenseVoice int8）一键部署脚本
│   ├── cli.ts              # 本地运维 CLI（改密、邀请码、Bot 管理、列用户、Bot 越权会话清理）
│   └── API.md              # 完整 HTTP & WebSocket 接口文档
├── clients/electron/       # Windows 桌面端（Electron + React + TypeScript + Vite）
├── lib/                    # Android 手机端（Flutter Material 3 · 海雾青屿）
├── plugin/                 # DSH 双向互通插件（通过 WS 接入青屿服务端）
├── installer/              # Windows Inno Setup 安装器脚本（支持静默覆盖升级）
└── .github/workflows/      # App 双端（build.yml -> latest-build）与插件（plugin.yml -> plugin-latest）独立 CI
```

---

## 下载客户端与插件

前往本仓库的 **[Releases](../../releases)** 页面（仅保留最新构建，自动覆盖更新）：
- **客户端最新构建（`latest-build`）**：
  - Android 安装包：`dsh-chat.apk`（支持在 App「我的 → 关于与更新」内直接流式下载安装）
  - Windows 安装包：`dsh-chat-setup.exe`（支持自定义目录、桌面快捷方式及应用内一键静默更新）
  - Windows 便携版：`dsh-chat-windows.zip`（解压运行 `dsh_chat.exe`）
- **DSH Bot 插件最新构建（`plugin-latest` 预发布）**：
  - 下载 `dsh-plugin-chat-<version>.tgz` 解包安装到 DSH 插件目录，配置说明见 [plugin/README.md](plugin/README.md)。

---

## 服务端快速部署（Linux / Node.js 22+）

### 1. 拉取并启动后端

```bash
git clone https://github.com/J1nxi-youmi/dsh-chat.git
cd dsh-chat/server
npm install
cp -n .env.example .env
# 编辑 .env，设置 PUBLIC_URL=https://你的域名
npm start
```

> 首次启动空库时，控制台会打印管理员账号 `10001` 的初始随机密码，请妥善保存。公网访问建议通过 Nginx / Caddy / Cloudflare Tunnel 反向代理 HTTP 与 WebSocket（`/ws`）至 `127.0.0.1:3000` 并启用 HTTPS。

### 2. 配置 `systemd` 后台永久保活

```bash
NODE_BIN=$(which node)
NODE_DIR=$(dirname "$NODE_BIN")

cat > /etc/systemd/system/qingyu.service <<EOF
[Unit]
Description=Qingyu IM Server
After=network.target

[Service]
Type=simple
WorkingDirectory=/root/dsh-chat/server
Environment=PATH=${NODE_DIR}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
Environment=NODE_ENV=production
ExecStart=${NODE_BIN} /root/dsh-chat/server/node_modules/.bin/tsx index.ts
Restart=always
RestartSec=3
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now qingyu
```

### 3. 一键部署云端本地语音转文字（可选，双端共用）

内置阿里开源 `SenseVoice-small int8` 量化模型（纯 CPU 约 1 秒出简体中文结果，Windows 与 Android 端共用 `POST /api/transcribe`）：

```bash
cd /root/dsh-chat && bash server/scripts/install-local-asr.sh
```

> 也可以在 `server/.env` 中配置 `STT_API_URL` / `STT_API_KEY` 使用云端 OpenAI 兼容语音转写接口。

### 4. 存量 Bot 会话清理（从旧版升级时可选）

```bash
cd /root/dsh-chat/server && npm run cleanup-bot-rooms -- --apply --backfill-admin-friend
```

---

## 更多文档

- 服务端接口文档：[server/API.md](server/API.md)
- DSH 插件说明：[plugin/README.md](plugin/README.md)
- 更新日志：[CHANGELOG.md](CHANGELOG.md) · [plugin/CHANGELOG.md](plugin/CHANGELOG.md)
