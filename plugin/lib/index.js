import z from '@deepseek-ai/schemastery';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { StarlitBridge } from './bridge/bridge.js';
import { createBridgeServer } from './bridge/server.js';
import { BridgeConfigStore } from './config-store.js';
import { QingyuBotAdapter } from './qingyu-bot.js';
import { registerQingyuWebRoutes } from './web-routes.js';

/** Cordis 插件名。 */
export const name = 'chat';

/** 插件描述：DSH 插件列表里显示的那行字。 */
export const description =
  '青屿（Qingyu IM v2.3）DSH 双向互通插件：支持多房间会话绑定、双向图文/贴纸/表情、群聊回复门槛停轮、被点名后接着听、连发攒批与独立 DSH 设置面板。';

/** 依赖 DSH 的模型与会话注册表（其余 webServer / attachments / sessions 按需探测，兼容老宿主）。 */
export const inject = ['llm', 'agents'];

/** 插件配置表：DSH 的「插件 → 设置」页按此渲染（同时完整配置也在独立「设置 → 青屿 IM」面板中可视化管理）。 */
export const Config = z.object({
  qingyuServerUrl: z
    .string()
    .default('')
    .description('青屿 v2.3 服务器地址（如 https://qy.example.com），也可通过环境变量 QINGYU_SERVER_URL 指定'),
  qingyuBotToken: z
    .string()
    .default('')
    .description('青屿 Bot 接入 Token（在青屿客户端「设置 → Bot」创建并复制；留空则读取环境变量 QINGYU_BOT_TOKEN）'),
  qingyuWhitelist: z
    .string()
    .default('10001')
    .description('白名单 UID（逗号分隔，未绑定房间时白名单按房间隔离上下文并享有完整权限）'),
  qingyuGroupReplyMode: z
    .union([z.const('mention'), z.const('all')])
    .default('mention')
    .description('群聊触发策略：mention（提及 Bot 昵称或 @UID 时回复）/ all（回复全部群消息）'),
  mode: z
    .union([z.const('chat'), z.const('agent')])
    .default('chat')
    .description('未绑定房间回退内置桥时的模式：chat 走模型通道；agent 开启 DSH 会话'),
  persona: z
    .union([z.const('dsh'), z.const('starlit')])
    .default('dsh')
    .description('内置桥 agent 模式下的人设选择'),
  tools: z.boolean().default(false).description('内置桥 agent 模式下是否开放工具权限'),
  sessionKey: z
    .union([z.const('fixed'), z.const('auto'), z.const('model')])
    .default('fixed')
    .description('内置桥会话复用策略'),
  sessionId: z.string().default('').description('可选：内置桥绑定到指定的已有 DSH 会话 ID'),
  bridgePort: z
    .natural()
    .min(1)
    .max(65535)
    .default(8790)
    .description('内部回环桥端口（仅监听 127.0.0.1，不对外暴露）'),
  baseUrl: z
    .string()
    .default('')
    .description('高级选项：留空 = 使用内置 DSH 桥；填写则转发到外部 OpenAI 兼容接口'),
  apiKey: z.string().default('').description('外部 baseUrl 对应的 API Key（使用内置桥时留空）'),
});

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');

function readPluginVersion() {
  try {
    const pkg = JSON.parse(readFileSync(join(ROOT, 'package.json'), 'utf8'));
    return String(pkg.version || '0.5.0');
  } catch {
    return '0.5.0';
  }
}

/**
 * 青屿 IM v2.3 全功能双向 DSH 插件入口。
 *
 * @param {any} ctx
 * @param {any} config
 */
export async function apply(ctx, config = {}) {
  const logger = ctx.logger?.('chat');
  const version = readPluginVersion();

  let baseUrl = String(config?.baseUrl ?? '').trim();
  let apiKey = String(config?.apiKey ?? '');
  let bridge = null;
  let bridgeServer = null;

  if (!baseUrl) {
    const bridgeHost = '127.0.0.1';
    const bridgePort = Number(config?.bridgePort ?? 8790);
    const bridgeToken = 'qingyu-internal-bridge';
    const bridgeConfig = {
      host: bridgeHost,
      port: bridgePort,
      token: bridgeToken,
      mode: config?.mode === 'agent' ? 'agent' : 'chat',
      sessionKey: ['auto', 'model', 'fixed'].includes(config?.sessionKey)
        ? config.sessionKey
        : 'fixed',
      sessionId: String(config?.sessionId ?? '').trim(),
      persona: config?.persona === 'starlit' ? 'starlit' : 'dsh',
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
      const onError = (error) =>
        reject(new Error(`内置桥监听 ${bridgeHost}:${bridgePort} 失败：${error.message}`));
      bridgeServer.once('error', onError);
      bridgeServer.listen(bridgePort, bridgeHost, () => {
        bridgeServer.off('error', onError);
        resolve();
      });
    });
    baseUrl = `http://${bridgeHost}:${bridgePort}/v1`;
    apiKey = bridgeToken;
    logger?.info?.(
      `[qingyu-bot] 内置 DSH 会话桥已就绪：${baseUrl}（mode=${bridgeConfig.mode}）`,
    );
  }

  const seedServerUrl = String(
    config?.qingyuServerUrl ?? process.env.QINGYU_SERVER_URL ?? '',
  ).trim();
  const seedBotToken = String(
    config?.qingyuBotToken ?? process.env.QINGYU_BOT_TOKEN ?? '',
  ).trim();

  const configStore = new BridgeConfigStore({
    seed: {
      // 若通过 cordis.patch.yml 或环境变量直接配好了地址与 Token，默认自动开启连接兼容旧用法
      enabled: Boolean(seedServerUrl && seedBotToken),
      serverUrl: seedServerUrl,
      botToken: seedBotToken,
      whitelist: config?.qingyuWhitelist ?? '10001',
      groupReplyMode: config?.qingyuGroupReplyMode === 'all' ? 'all' : 'mention',
    },
  });

  const qingyuBot = new QingyuBotAdapter({
    ctx,
    configStore,
    bridgeBaseUrl: baseUrl,
    bridgeApiKey: apiKey,
    version,
    logger,
  });

  registerQingyuWebRoutes(ctx, qingyuBot);
  qingyuBot.start();

  ctx.effect(() => () => {
    try {
      qingyuBot.stop();
    } catch {
      /* ignore */
    }
    try {
      bridgeServer?.close();
    } catch {
      /* ignore */
    }
    void bridge?.stop();
  });
}
