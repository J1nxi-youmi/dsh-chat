import { generateInviteCode, generateRandomPassword, hashPassword } from './src/crypto.mjs';
import { openDatabase } from './src/db.mjs';
import { loadEnvFile } from './src/env.mjs';

loadEnvFile();

const [, , command, ...args] = process.argv;

function printUsage() {
  console.log(`青屿后端本地运维 CLI

用法：
  node server/cli.mjs reset-password <uid> [new_password]
      重置指定 UID 的密码（省略密码则随机生成），并立即失效其全部旧 Token

  node server/cli.mjs create-invite [--max-uses=1] [--note="说明"]
      生成注册邀请码并写入数据库

  node server/cli.mjs list-users
      列出当前数据库中的所有用户
`);
}

if (!command || command === '-h' || command === '--help') {
  printUsage();
  process.exit(0);
}

const { db } = openDatabase();

try {
  if (command === 'reset-password') {
    const uid = (args[0] || '').trim();
    if (!uid) {
      console.error('错误：请指定要重置密码的 UID。');
      process.exit(1);
    }
    const user = db.prepare('SELECT uid, nickname FROM users WHERE uid = ?').get(uid);
    if (!user) {
      console.error(`错误：未找到 UID 为 "${uid}" 的用户。`);
      process.exit(1);
    }
    const newPassword = args[1] || generateRandomPassword(14);
    if (newPassword.length < 6) {
      console.error('错误：新密码长度至少为 6 位。');
      process.exit(1);
    }
    const now = new Date().toISOString();
    db.prepare('UPDATE users SET password_hash = ?, updated_at = ? WHERE uid = ?').run(
      hashPassword(newPassword),
      now,
      uid,
    );
    const deleted = db.prepare('DELETE FROM sessions WHERE uid = ?').run(uid);
    console.log(`已重置用户 ${user.uid}（${user.nickname}）的密码：`);
    console.log(`  新密码：${newPassword}`);
    console.log(`  已失效旧登录会话数：${deleted.changes}`);
  } else if (command === 'create-invite') {
    let maxUses = 1;
    let note = '';
    for (const arg of args) {
      if (arg.startsWith('--max-uses=')) {
        const parsed = Number(arg.slice('--max-uses='.length));
        if (Number.isInteger(parsed) && parsed > 0) maxUses = parsed;
      } else if (arg.startsWith('--note=')) {
        note = arg.slice('--note='.length).trim();
      }
    }
    const code = generateInviteCode();
    const now = new Date().toISOString();
    db.prepare(`
      INSERT INTO invites (code, max_uses, used_count, note, created_at)
      VALUES (?, ?, 0, ?, ?)
    `).run(code, maxUses, note || null, now);
    console.log('已生成邀请码：');
    console.log(`  邀请码：${code}`);
    console.log(`  最大使用次数：${maxUses}`);
    if (note) console.log(`  备注：${note}`);
  } else if (command === 'list-users') {
    const users = db
      .prepare('SELECT uid, nickname, role, avatar_url, created_at FROM users ORDER BY created_at ASC')
      .all();
    if (users.length === 0) {
      console.log('当前暂无用户。');
    } else {
      console.table(users);
    }
  } else {
    console.error(`未知子命令：${command}`);
    printUsage();
    process.exit(1);
  }
} finally {
  db.close();
}
