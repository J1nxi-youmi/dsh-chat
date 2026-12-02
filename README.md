# 青屿（Qingyu IM）

自托管私有即时通讯系统（v2.3 全栈架构）：**独立 Node.js 22+ 权威服务端** + **Windows（Electron）桌面端** + **Android（Flutter）手机端** + **轻量 DSH Bot 接入插件**。

- **完全私有化**：客户端不硬编码域名，首屏输入自有域名完成同源握手（`GET /api/handshake`），本地缓存按域名严格隔离；
- **零 C++ 原生编译依赖**：服务端基于 Node.js 22+ 原生 `node:sqlite` + 串行写队列 + `BEGIN IMMEDIATE` 事务；
- **人与人 / 人与 AI 解耦**：DSH 作为普通 Bot 账号（`90001+` 号段）通过 WebSocket 接入，Bot 离线不影响人与人正常聊天。

---

## 界面预览

### 独立服务器连接与登录小窗（`540 × 620`）
![青屿独立登录与握手小窗](docs/screenshots/v23-login.jpg)

### Windows 三栏主界面（纵向导航 + 表情包 + 附件预览 + 右键菜单）
![青屿三栏桌面端主界面](docs/screenshots/v23-desktop.jpg)

### 应用内图片全屏灯箱 & 设置 / 一键静默更新页
![青屿图片灯箱与设置更新页](docs/screenshots/v23-lightbox-settings.jpg)

---

## 仓库结构

```text
.
├── server/                 # Node.js 22+ TypeScript 权威服务端（HTTP + WS + SQLite + 本地语音转文字）
│   ├── src/                # 握手、认证、设备、管理员 Bot/邀请码、好友、会话、群成员、消息、富媒体、转写
│   ├── scripts/            # 云端本地语音转文字（sherpa-onnx + SenseVoice int8）一键部署脚本
│   ├── cli.ts              # 本地运维 CLI（改密、邀请码、Bot 管理、列用户）
│   └── API.md              # 完整 HTTP & WebSocket 接口文档
├── clients/electron/       # Windows 桌面端（Electron + React + TypeScript + Vite）
├── lib/                    # Android 手机端（Flutter Material 3）
├── plugin/                 # 轻量 DSH Bot 接入插件（通过 WS 接入青屿 v2.3 服务端）
├── installer/              # Windows Inno Setup 安装器脚本（支持静默覆盖升级）
└── .github/workflows/      # 双端拆分 CI（build-android.yml + build-windows.yml -> build.yml 汇总发版；plugin.yml 独立发版）
```

---

## 核心特性

### Windows 桌面端（Electron）
- **独立登录小窗 & 三栏主界面**：未登录阶段为 `540 × 620` 独立居中窗口，登录后自动展开为三栏布局（最左侧纵向「消息 / 联系人 / 设置」导航栏）；
- **原生渲染与虚拟列表**：采用 `Microsoft YaHei UI` 系统次像素渲染（跟随系统/手动浅深色切换），`@tanstack/react-virtual` 虚拟列表 + 按 `host` 隔离本地缓存 0ms 首屏秒开；
- **完整富媒体与交互**：窗口拖拽上传 & `Ctrl + V` 粘贴进入待发送预览栏、图片应用内全屏灯箱（缩放/另存为/ESC）、自定义表情包面板、语音录制/播放与一键转文字、消息与会话右键菜单、`Ctrl + K` 快捷搜索；
- **桌面常驻与一键静默更新**：支持关闭窗口最小化到系统托盘后台收消息与原生桌面通知；内置「更新」页流式下载安装包、SHA256 校验、静默覆盖安装并自动重启；
- **管理员图形化管理**：管理员 `10001` 可直接在客户端「设置 → 邀请码 / Bot」管理邀请码、创建 Bot、修改 Bot 昵称/上传头像、签发与复制 Token。

### Android 手机端（Flutter）
- 完整对接青屿 v2.3 握手协议、UID 登录与邀请码注册、原生 WebSocket 实时推送与断线重连；
- 底部「消息 / 联系人」导航栏，支持好友搜索审批、好友资料卡、我的群聊与成员管理、新建群聊、已读同步、图片/文件上传与全屏缩放预览、语音气泡一键转文字。

### 轻量 DSH Bot 插件（`plugin/`）
- 专注通过 WebSocket 接入青屿 v2.3 服务端，内置本机回环 DSH 会话桥；
- 支持白名单上下文隔离（`qingyu:owner:<roomId>` vs `qingyu:<roomId>:<uid>`）、幂等防重发（`client_msg_id = bot:<msg.id>`）、群聊 `@`/昵称触发策略及语音消息自动转文字理解。

---

## 下载客户端与插件

前往本仓库的 **[Releases](../../releases)** 页面：
- **客户端最新构建（`latest-build`）**：
  - Windows 安装包：`dsh-chat-setup.exe`（支持自定义目录、桌面快捷方式及应用内一键静默更新）
  - Windows 便携版：`dsh-chat-windows.zip`（解压运行 `dsh_chat.exe`）
  - Android 安装包：`dsh-chat.apk`
- **DSH Bot 插件（`plugin-v*` 预发布）**：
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

> 首次启动空库时，控制台会打印管理员账号 `10001` 的初始随机密码，请妥善保存。公网访问建议通过 Nginx / Caddy 反向代理 HTTP 与 WebSocket（`/ws`）至 `127.0.0.1:3000` 并启用 HTTPS。

### 2. 配置 `systemd` 后台永久保活

```bash
NODE_BIN=$(which node)
NODE_DIR=$(dirname "$NODE_BIN")

cat > /etc/systemd/system/qingyu.service <<EOF
[Unit]
Description=Qingyu IM v2.3 Server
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

---

## 更多文档

- 服务端接口文档：[server/API.md](server/API.md)
- DSH 插件说明：[plugin/README.md](plugin/README.md)
- 更新日志：[CHANGELOG.md](CHANGELOG.md) · [plugin/CHANGELOG.md](plugin/CHANGELOG.md)
