# 青屿后端（Qingyu Server · v2.3）

严格按 `docs/im_v2_3.md` 终稿实现的 **Node.js 22+ TypeScript** 权威服务端，基于原生 `node:sqlite`（单写连接 + `withWriteQueue` + `BEGIN IMMEDIATE`）与 `ws` 网关，无任何需要 C++ 编译的原生依赖。

## 快速启动

```bash
cd server
npm install
cp .env.example .env
# 编辑 .env，设置 PUBLIC_URL=https://qy.j1nxidsh.top
npm start
```

首次启动数据库为空时，服务端会按外键顺序自动初始化：
1. Bot `90001`（DSH）
2. 群号 `groups` 起点（`100001+`）
3. 管理员账号 `10001`（控制台打印初始随机密码）与默认私聊 `dm:10001_90001`

## 运维 CLI

```bash
# 重置指定 UID 密码并吊销其全部设备 token
npm run reset-password -- 10001

# 生成 72 小时有效的注册邀请码
npm run create-invite -- --hours=72

# 为 90001 号 DSH Bot 签发设备 token（写入环境变量 QINGYU_BOT_TOKEN）
npm run create-bot-token -- dsh-plugin-qingyu

# 查看全部用户
npx tsx cli.ts list-users
```

## 接口文档

完整 HTTP 与 WebSocket 协议见 [API.md](./API.md)。
