# 青屿后端（Qingyu Server）

基于 **Node.js 22+** 零第三方依赖实现，直接使用内置 `node:sqlite` 与 `node:crypto`（scrypt），与根目录 Flutter 客户端协议 100% 对齐。

## 快速启动

```bash
cd server
cp .env.example .env
# 按需编辑 .env，将 PUBLIC_URL 改为你的公网域名（例如 https://qy.j1nxidsh.top）
node index.mjs
```

首次启动数据库为空时，会自动在 `server/data/qingyu.db` 初始化管理员账号，并在控制台打印初始 `UID` 与随机密码。

## 本地运维 CLI

```bash
# 重置指定 UID 密码（省略密码则随机生成），并立即失效其全部旧 Token
node server/cli.mjs reset-password 10001

# 生成邀请码
node server/cli.mjs create-invite --max-uses=5 --note="内测邀请"

# 查看所有用户
node server/cli.mjs list-users
```

## DSH Bot / 插件消息钩子

可通过 `createQingyuServer()` 暴露的 `hooks` 注册自定义消息监听与回复逻辑，详见 `server/src/hooks.mjs`。
