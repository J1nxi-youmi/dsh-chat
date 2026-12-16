import fs from 'node:fs';
import path from 'node:path';

import {
  generateInviteCode,
  generateRandomPassword,
  hashPassword,
  issueDeviceToken,
  newId,
} from './src/crypto.js';
import { ADMIN_UID, allocateBotUid, openDatabase, runWriteTx } from './src/db.js';
import { loadEnvFile } from './src/env.js';
import { cleanupUnauthorizedBotRooms } from './src/friends.js';
import { detectImageType } from './src/http-utils.js';

loadEnvFile();

const [, , command, ...args] = process.argv;

function printUsage(): void {
  console.log(`青屿后端 v2.3 本地运维 CLI

用法：
  npx tsx cli.ts create-bot <昵称> [--password=登录密码] [--avatar=/path/to/img.png]
      在 90001+ 号段创建新的 Bot 账号（支持用客户端登录后自由修改昵称和头像），并签发首个接入 Token

  npx tsx cli.ts update-bot <bot_uid> [--name=新昵称] [--avatar=/path/to/img.png]
      修改指定 Bot 账号的昵称或头像

  npx tsx cli.ts delete-bot <bot_uid>
      删除指定 Bot 账号并清理其设备 Token

  npx tsx cli.ts create-bot-token <bot_uid> [device_name]
      为指定 Bot UID 签发新的设备 Token（用于环境变量 QINGYU_BOT_TOKEN）

  npx tsx cli.ts reset-password <uid> [new_password]
      重置指定 UID 的密码（省略密码则随机生成），并立即吊销其全部设备 token

  npx tsx cli.ts create-invite [--hours=72]
      生成注册邀请码（默认 72 小时有效）

  npx tsx cli.ts list-users
      列出当前数据库中的所有用户与 Bot

  npx tsx cli.ts cleanup-bot-rooms [--apply] [--backfill-admin-friend]
      扫描并清理非授权账号与 Bot 之间默认生成的私聊房间、成员关系及历史记录
      （默认仅预览，加 --apply 执行删除；加 --backfill-admin-friend 为管理员 10001 补写已有 Bot 的好友关系）
`);
}

if (!command || command === '-h' || command === '--help') {
  printUsage();
  process.exit(0);
}

const { db, avatarsDir } = openDatabase();

function installAvatarFile(uid: number, avatarFilePath: string): string {
  const resolved = path.resolve(avatarFilePath);
  if (!fs.existsSync(resolved)) {
    throw new Error(`头像文件不存在：${resolved}`);
  }
  const bytes = fs.readFileSync(resolved);
  if (bytes.length === 0 || bytes.length > 10 * 1024 * 1024) {
    throw new Error('头像文件不能为空且大小不能超过 10MB');
  }
  const detected = detectImageType(bytes);
  if (!detected) {
    throw new Error('头像仅支持 jpg、png、webp 格式');
  }
  fs.mkdirSync(avatarsDir, { recursive: true });
  const filename = `${uid}_${Date.now()}.${detected.ext}`;
  fs.writeFileSync(path.join(avatarsDir, filename), bytes);
  return `/api/avatars/${filename}`;
}

function getFlag(flagPrefix: string): string | undefined {
  for (const arg of args) {
    if (arg.startsWith(flagPrefix)) {
      return arg.slice(flagPrefix.length);
    }
  }
  return undefined;
}

async function main(): Promise<void> {
  if (command === 'create-bot') {
    const nickname = (args.find((a) => !a.startsWith('--')) || '').trim();
    if (!nickname || nickname.length > 32) {
      console.error('错误：请提供 Bot 昵称（1~32 字符），例如：npm run create-bot -- 小青');
      process.exit(1);
    }

    const customPassword = getFlag('--password=');
    const password = customPassword || generateRandomPassword(14);
    if (password.length < 6) {
      console.error('错误：密码长度至少为 6 位。');
      process.exit(1);
    }
    const avatarPath = getFlag('--avatar=');
    const now = Date.now();
    const { raw, hash } = issueDeviceToken();
    const deviceId = newId('bot');

    const botUid = await runWriteTx(db, () => {
      const nextUid = allocateBotUid(db);
      const avatarUrl = avatarPath ? installAvatarFile(nextUid, avatarPath) : '';
      db.prepare(`
        INSERT INTO users (uid, role, nickname, avatar_url, password_hash, created_at)
        VALUES (?, 'bot', ?, ?, ?, ?)
      `).run(nextUid, nickname, avatarUrl, hashPassword(password), now);

      db.prepare(`
        INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
        VALUES (?, ?, 'bot', ?, ?, '', '', ?)
      `).run(deviceId, nextUid, `bot-${nickname}`, hash, now);

      return nextUid;
    });

    console.log(`已创建 Bot 账号：`);
    console.log(`  UID:       ${botUid}`);
    console.log(`  昵称:      ${nickname}`);
    console.log(`  登录密码:  ${password}（可直接用客户端登录修改昵称与头像）`);
    console.log(`  DEVICE_ID: ${deviceId}`);
    console.log(`  TOKEN:     ${raw}（请保存用于 QINGYU_BOT_TOKEN，仅展示一次）`);
    return;
  }

  if (command === 'update-bot') {
    const uid = Number((args[0] || '').trim());
    if (!Number.isInteger(uid) || uid < 90001) {
      console.error('错误：请指定有效的 Bot UID（>= 90001）。');
      process.exit(1);
    }
    const user = db
      .prepare("SELECT uid, nickname, avatar_url FROM users WHERE uid = ? AND role = 'bot'")
      .get(uid) as { uid: number; nickname: string; avatar_url: string } | undefined;
    if (!user) {
      console.error(`错误：未找到 UID 为 ${uid} 的 Bot 账号。`);
      process.exit(1);
    }

    const newName = getFlag('--name=')?.trim();
    const avatarPath = getFlag('--avatar=');
    if (!newName && !avatarPath) {
      console.error('错误：请至少指定 --name=新昵称 或 --avatar=/path/to/img.png 之一。');
      process.exit(1);
    }

    const finalName = newName || user.nickname;
    const finalAvatar = avatarPath ? installAvatarFile(uid, avatarPath) : user.avatar_url;

    await runWriteTx(db, () => {
      db.prepare('UPDATE users SET nickname = ?, avatar_url = ? WHERE uid = ?').run(
        finalName,
        finalAvatar,
        uid,
      );
    });

    console.log(`已更新 Bot ${uid} 资料：`);
    console.log(`  昵称: ${finalName}`);
    console.log(`  头像: ${finalAvatar || '（未设置）'}`);
    return;
  }

  if (command === 'delete-bot') {
    const uid = Number((args[0] || '').trim());
    if (!Number.isInteger(uid) || uid < 90001) {
      console.error('错误：请指定有效的 Bot UID（>= 90001）。');
      process.exit(1);
    }
    const changes = await runWriteTx(db, () => {
      return db.prepare("DELETE FROM users WHERE uid = ? AND role = 'bot'").run(uid).changes;
    });
    if (changes === 0) {
      console.error(`错误：未找到 UID 为 ${uid} 的 Bot 账号。`);
      process.exit(1);
    }
    console.log(`已删除 Bot 账号 ${uid} 及其关联设备 Token。`);
    return;
  }

  if (command === 'create-bot-token') {
    const firstArg = (args[0] || '').trim();
    const uid = Number(firstArg);
    if (!Number.isInteger(uid) || uid < 90001) {
      console.error('错误：请指定有效的 Bot UID，例如：npm run create-bot-token -- 90001 dsh-plugin');
      process.exit(1);
    }
    const bot = db
      .prepare("SELECT uid, nickname FROM users WHERE uid = ? AND role = 'bot'")
      .get(uid) as { uid: number; nickname: string } | undefined;
    if (!bot) {
      console.error(`错误：未找到 UID 为 ${uid} 的 Bot 账号，请先用 create-bot 创建。`);
      process.exit(1);
    }

    const deviceName = (args[1] || `bot-${bot.uid}`).trim();
    const { raw, hash } = issueDeviceToken();
    const deviceId = newId('bot');
    const now = Date.now();
    await runWriteTx(db, () => {
      db.prepare(`
        INSERT INTO devices (id, uid, platform, device_name, token_hash, push_provider, push_url, last_seen_at)
        VALUES (?, ?, 'bot', ?, ?, '', '', ?)
      `).run(deviceId, bot.uid, deviceName, hash, now);
    });
    console.log(`已为 Bot ${bot.uid}（${bot.nickname}）签发设备 Token（仅展示一次）：`);
    console.log(`  DEVICE_ID: ${deviceId}`);
    console.log(`  TOKEN:     ${raw}`);
    return;
  }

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
    const hoursRaw = getFlag('--hours=');
    if (hoursRaw) {
      const parsed = Number(hoursRaw);
      if (Number.isFinite(parsed) && parsed > 0) hours = parsed;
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

  if (command === 'list-users') {
    const users = db
      .prepare('SELECT uid, role, nickname, avatar_url, created_at FROM users ORDER BY uid ASC')
      .all();
    console.table(users);
    return;
  }

  if (command === 'cleanup-bot-rooms') {
    const apply = args.includes('--apply');
    const backfillAdminFriend = args.includes('--backfill-admin-friend');
    const result = await cleanupUnauthorizedBotRooms(db, { apply, backfillAdminFriend });

    console.log(
      result.dry_run
        ? '[预览模式] 以下非授权账号与 Bot 的默认私聊房间将被清理（加 --apply 执行）：'
        : `[已执行] 共清理 ${result.deleted_count} 个非授权 Bot 私聊房间（含成员与历史消息）：`,
    );
    if (result.unauthorized_rooms.length > 0) {
      console.table(result.unauthorized_rooms);
    } else {
      console.log('  无需要清理的非授权 Bot 私聊房间。');
    }
    if (result.backfilled_admin_bots.length > 0) {
      console.log(
        result.dry_run
          ? `[预览模式] 将为管理员 ${ADMIN_UID} 补写以下 Bot 的好友关系：${result.backfilled_admin_bots.join(', ')}`
          : `[已执行] 已为管理员 ${ADMIN_UID} 补写以下 Bot 的好友关系：${result.backfilled_admin_bots.join(', ')}`,
      );
    }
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
