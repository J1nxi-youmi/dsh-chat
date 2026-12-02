import z from '@deepseek-ai/schemastery';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { StarlitBridge } from './bridge/bridge.js';
import { createBridgeServer } from './bridge/server.js';
import { QingyuBotAdapter } from './qingyu-bot.js';

/** Cordis 插件名。 */
export const name = 'chat';

/** 插件描述：DSH 插件列表里显示的那行字。 */
export const description =
  '聊天客户端后端：手机/桌面 App + 网页端，消息可靠投递（断线补发），我的资料云同步，App 内热更新。';

/** 二合一：聊天服务自己跑 DSH 会话，所以要模型和会话注册表。 */
export const inject = ['llm', 'agents'];

/** 插件配置表：DSH 的「插件 → 设置」页就是按它渲染的。 */
export const Config = z.object({
  host: z.string().default('0.0.0.0').description('监听地址；只给本机用填 localhost'),
  port: z.natural().min(1).max(65535).default(8792).description('聊天服务端口，App 连这个'),
  token: z.string().default('').description('访问令牌；App 里要填同一个，留空会自动生成'),
  baseUrl: z.string().default('').description('留空 = 用插件自带的桥；填了就转发给这个 OpenAI 兼容地址'),
  apiKey: z.string().default('').description('baseUrl 对应的令牌'),
  bridgePort: z.natural().min(1).max(65535).default(8790).description('内置桥在本机的端口'),
  sessionKey: z.union([z.const('fixed'), z.const('auto'), z.const('model')]).default('fixed').description('fixed：所有聊天共用一条会话（默认）；auto：按角色设定分；model：按 model 字段分'),
  sessionId: z.string().default('').description('想写进已有会话就填它的 id；留空会自动建一条并一直复用'),
  mode: z.union([z.const('chat'), z.const('agent')]).default('chat').description('chat 只走模型通道；agent 会开真实会话、能调工具'),
  persona: z.union([z.const('dsh'), z.const('starlit')]).default('dsh').description('agent 模式下是否注入星伴人设'),
  tools: z.boolean().default(false).description('agent 模式下是否放开工具'),
  relayUrl: z.string().default('').description('中转地址（跨网用，可留空）'),
  relayRoom: z.string().default('').description('中转房间'),
  relayKey: z.string().default('').description('中转密钥'),
  qingyuServerUrl: z.string().default('').description('青屿 v2.3 服务器地址（如 https://qy.example.com）；填写后将作为 Bot 自动接入'),
  qingyuBotToken: z.string().default('').description('青屿 Bot 接入 Token（留空则自动读取环境变量 QINGYU_BOT_TOKEN）'),
  qingyuWhitelist: z.string().default('10001').description('青屿白名单 UID（逗号分隔，用于按群/私聊隔离上下文与工具权限）'),
  qingyuGroupReplyMode: z.union([z.const('mention'), z.const('all')]).default('mention').description('青屿群聊回复策略：mention（提及昵称或 @UID 时回复）/ all（回复所有群消息）'),
});

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');
const SERVER = join(ROOT, 'server.mjs');
const HOST = join(ROOT, 'relay', 'host.mjs');

/**
 * dsh-chat：聊天 App 的后端（网页端 + HTTP API），自带「跑 DSH 会话」的桥。
 *
 * - 不填 `baseUrl`：插件内部起一座桥（只监听本机回环），把对话交给
 *   指定的 DSH 会话跑，不需要再装 `dsh-plugin-starlit-bridge`；
 * - 填了 `baseUrl`：照旧转发给任意 OpenAI 兼容后端（保留旧用法）。
 *
 * `sessionKey: fixed` + `sessionId` 可以让所有聊天都写进同一条已有会话，
 * 而不是每开一个对话就新建一条。
 *
 * @param {any} ctx
 * @param {any} config
 */
export async function apply(ctx, config = {}) {
  const logger = ctx.logger?.('chat');
  const host = String(config?.host ?? '0.0.0.0');
  const port = Number(config?.port ?? 8792);
  const token = String(config?.token ?? '');
  const relayUrl = String(config?.relayUrl ?? '').trim();
  const relayRoom = String(config?.relayRoom ?? '').trim();
  const relayKey = String(config?.relayKey ?? '').trim();

  let baseUrl = String(config?.baseUrl ?? '').trim();
  let apiKey = String(config?.apiKey ?? '');
  let bridge = null;
  let bridgeServer = null;

  // 没配上游地址 = 用插件自带的桥，直接跑这条 DSH 里的会话。
  if (!baseUrl) {
    const bridgeHost = String(config?.bridgeHost ?? '127.0.0.1');
    const bridgePort = Number(config?.bridgePort ?? 8790);
    const bridgeToken = String(config?.bridgeToken ?? token);
    const bridgeConfig = {
      host: bridgeHost,
      port: bridgePort,
      token: bridgeToken,
      mode: config?.mode === 'agent' ? 'agent' : 'chat',
      // 默认 fixed：所有聊天共用一条会话，而不是每个对话新建一条。
      sessionKey: ['auto', 'model', 'fixed'].includes(config?.sessionKey) ? config.sessionKey : 'fixed',
      sessionId: String(config?.sessionId ?? '').trim(),
      persona: config?.persona === 'dsh' ? 'dsh' : 'starlit',
      tools: config?.tools === true,
      timeoutMs: Number(config?.timeoutMs ?? 120_000),
      provider: String(config?.provider ?? ''),
      model: String(config?.model ?? ''),
      cwd: String(config?.cwd ?? process.cwd()),
      stateFile: join(ROOT, 'data', 'bridge-sessions.json'),
      debug: false,
      captureHttp: false,
    };
    bridge = new StarlitBridge({ ctx, config: bridgeConfig, logger });
    await bridge.start();
    bridgeServer = createBridgeServer({ bridge, config: bridgeConfig, logger });
    await new Promise((resolve, reject) => {
      const onError = (error) => reject(new Error(`内置桥监听 ${bridgeHost}:${bridgePort} 失败：${error.message}`));
      bridgeServer.once('error', onError);
      bridgeServer.listen(bridgePort, bridgeHost, () => {
        bridgeServer.off('error', onError);
        resolve();
      });
    });
    baseUrl = `http://127.0.0.1:${bridgePort}/v1`;
    apiKey = bridgeToken;
    logger?.info?.(`内置桥已启动：${baseUrl}（会话 ${bridge.sessionId ?? '(新建)'}，mode=${bridgeConfig.mode}）`);
  }

  const chat = spawn(process.execPath, [SERVER], {
    cwd: ROOT,
    env: {
      ...process.env,
      CHAT_HOST: host,
      CHAT_PORT: String(port),
      CHAT_TOKEN: token,
      CHAT_BASE_URL: baseUrl,
      CHAT_API_KEY: apiKey,
      CHAT_DATA_DIR: join(ROOT, 'data'),
    },
    stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true,
  });

  chat.stdout?.on('data', (chunk) => logger?.info?.(String(chunk).trim()));
  chat.stderr?.on('data', (chunk) => logger?.warn?.(String(chunk).trim()));
  chat.on('exit', (code) => logger?.warn?.(`聊天服务退出（code=${code}）`));
  logger?.info?.(`聊天服务已启动：http://${host}:${port}（上游 ${baseUrl}）`);

  /** @type {import('node:child_process').ChildProcess | null} */
  let relayHost = null;
  if (relayUrl && relayRoom && relayKey) {
    relayHost = spawn(process.execPath, [HOST], {
      cwd: ROOT,
      env: {
        ...process.env,
        RELAY_URL: relayUrl,
        ROOM: relayRoom,
        KEY: relayKey,
        CHAT_TARGET: `http://127.0.0.1:${port}`,
        CHAT_TOKEN: token,
      },
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    });
    relayHost.stdout?.on('data', (chunk) => logger?.info?.(`[relay] ${String(chunk).trim()}`));
    relayHost.stderr?.on('data', (chunk) => logger?.warn?.(`[relay] ${String(chunk).trim()}`));
    relayHost.on('exit', (code) => logger?.warn?.(`中转适配器退出（code=${code}）`));
    logger?.info?.(`已连中转：${relayUrl}（房间 ${relayRoom}）`);
  }

  /** @type {QingyuBotAdapter | null} */
  let qingyuBot = null;
  const qingyuServerUrl = String(config?.qingyuServerUrl ?? process.env.QINGYU_SERVER_URL ?? '').trim();
  const qingyuBotToken = String(config?.qingyuBotToken ?? process.env.QINGYU_BOT_TOKEN ?? '').trim();
  if (qingyuServerUrl && qingyuBotToken) {
    qingyuBot = new QingyuBotAdapter({
      serverUrl: qingyuServerUrl,
      botToken: qingyuBotToken,
      bridgeBaseUrl: baseUrl,
      bridgeApiKey: apiKey,
      whitelist: config?.qingyuWhitelist ?? '10001',
      groupReplyMode: config?.qingyuGroupReplyMode === 'all' ? 'all' : 'mention',
      logger,
    });
    qingyuBot.start();
  }

  ctx.effect(() => () => {
    try {
      qingyuBot?.stop();
    } catch {
      /* ignore */
    }
    for (const child of [relayHost, chat]) {
      try {
        child?.kill();
      } catch {
        /* 已经退了 */
      }
    }
    try {
      bridgeServer?.close();
    } catch {
      /* 已经关了 */
    }
    void bridge?.stop();
  });
}
