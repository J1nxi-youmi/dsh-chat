import {
  generateInviteCode,
  generateRandomPassword,
  hashPassword,
  issueDeviceToken,
  newId,
} from './src/crypto.js';
import { ADMIN_UID, BOT_DSH_UID, openDatabase, runWriteTx } from './src/db.js';
import { loadEnvFile } from './src/env.js';

loadEnvFile();

const [, , command, ...args] = process.argv;

function printUsage(): void {
  console.log(`青屿后端 v2.3 本地运维 CLI

用法：
  npx tsx cli.ts reset-password <uid> [new_password]
      重置指定 UID 的密码（省略密码则随机生成），并立即吊销其全部设备 token

  npx tsx cli.ts create-invite [--hours=72]
      生成注册邀请码（默认 72 小时有效）

  npx tsx cli.ts create-bot-token [device_name]
      为 90001 号 DSH Bot 签发设备 token（用于环境变量 QINGYU_BOT_TOKEN）

  npx tsx cli.ts list-users
      列出当前数据库中的所有用户
`);
}

if (!command || command === '-h' || command === '--help') {
  printUsage();
  process.exit(0);
}

const { db } = openDatabase();

async function main(): Promise<void> {
  if (command === 'reset-password') {
    const uid = Number((args[0] || '').trim());
    if (!Number.isInteger(uid) || uid <= 0) {
      console.error('错误：请指定有效的数字 UID。');
      process.exit(1);
    }
    const user = db.prepare('SELECT uid, nickname FROM users WHERE uid = ?').get(uid) as
      | { uid: number; nickname: string }
      | undefined;
    if (!user) {
      console.error(`错误：未找到 UID 为 ${uid} 的用户。`);
      process.exit(1);
    }
    const newPassword = args[1] || generateRandomPassword(14);
    if (newPassword.length < 6) {
      console.error('错误：新密码长度至少为 6 位。');
      process.exit(1);
    }
    const changes = await runWriteTx(db, () => {
      db.prepare('UPDATE users SET password_hash = ? WHERE uid = ?').run(
        hashPassword(newPassword),
        uid,
      );
      return db.prepare('DELETE FROM devices WHERE uid = ?').run(uid).changes;
    });
    console.log(`已重置用户 ${user.uid}（${user.nickname}）的密码：`);
    console.log(`  新密码：${newPassword}`);
    console.log(`  已吊销旧设备 token 数：${changes}`);
    return;
  }

  if (command === 'create-invite') {
    let hours = 72;
    for (const arg of args) {
      if (arg.startsWith('--hours=')) {
        const parsed = Number(arg.slice('--hours='.length));
        if (Number.isFinite(parsed) && parsed > 0) hours = parsed;
      }
    }
    const code = generateInviteCode();
    const now = Date.now();
    const expiresAt = now + Math.round(hours * 3600 * 1000);
    await runWriteTx(db, () => {
      db.prepare(`
        INSERT INTO invite_codes (code, created_by, used_by, expires_at, created_at)
        VALUES (?, ?, NULL, ?, ?)
      `).run(code, ADMIN_UID, expiresAt, now);
    });
    console.log('已生成邀请码：');
    console.log(`  邀请码：${code}`);
    console.log(`  过期时间：${new Date(expiresAt).toISOString()}`);
    return;
  }

  if (command === 'create-bot-token') {
    const deviceName = (args[0] || 'dsh-plugin-qingyu').trim();
    const { raw, hash } = issueDeviceToken();
    const deviceId = newId('bot');
    const now = Date.now();
    await runWriteTx(db, () => {
      db.prepare(`
        INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
        VALUES (?, ?, 'bot', ?, ?, '', '', ?)
      `).run(deviceId, BOT_DSH_UID, deviceName, hash, now);
    });
    console.log(`已为 Bot ${BOT_DSH_UID} 签发设备 Token（请写入环境变量 QINGYU_BOT_TOKEN，仅展示一次）：`);
    console.log(`  DEVICE_ID: ${deviceId}`);
    console.log(`  TOKEN:     ${raw}`);
    return;
  }

  if (command === 'list-users') {
    const users = db
      .prepare('SELECT uid, role, nickname, avatar_url, created_at FROM users ORDER BY uid ASC')
      .all();
    console.table(users);
    return;
  }

  console.error(`未知子命令：${command}`);
  printUsage();
  process.exit(1);
}

try {
  await main();
} finally {
  db.close();
}
