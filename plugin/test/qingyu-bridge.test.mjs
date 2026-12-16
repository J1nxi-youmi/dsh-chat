import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

import { BridgeConfigStore } from '../lib/config-store.js';
import { QingyuBotAdapter } from '../lib/qingyu-bot.js';
import { registerQingyuWebRoutes } from '../lib/web-routes.js';

const ROOT = resolve(fileURLToPath(new URL('..', import.meta.url)));

// 1x1 合法 PNG 字节
const TINY_PNG = Buffer.from(
  '89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000a49444154789c63000100000500010d0a2db40000000049454e44ae426082',
  'hex',
);

const tmp = mkdtempSync(join(tmpdir(), 'qingyu-plugin-test-'));

try {
  const stickerPath = join(tmp, 'cat.png');
  const emojiPath = join(tmp, 'happy.png');
  writeFileSync(stickerPath, TINY_PNG);
  writeFileSync(emojiPath, TINY_PNG);

  // Mock HTTP fetch capturing uploads & sends
  const sentMessages = [];
  const uploadedMedia = [];
  const mockFetch = async (url, init = {}) => {
    const u = String(url);
    if (u.includes('/api/media?')) {
      uploadedMedia.push({ url: u, size: init.body?.length || 0 });
      return {
        ok: true,
        status: 201,
        json: async () => ({
          id: `med_${uploadedMedia.length}`,
          kind: 'image',
          name: 'img.png',
          mime: 'image/png',
          size: init.body?.length || TINY_PNG.length,
        }),
      };
    }
    if (u.includes('/api/media/med_in_1')) {
      return {
        ok: true,
        status: 200,
        headers: new Headers({ 'content-type': 'image/png' }),
        arrayBuffer: async () => TINY_PNG,
      };
    }
    if (u.includes('/messages') && init.method === 'POST') {
      const body = JSON.parse(String(init.body || '{}'));
      sentMessages.push({ url: u, body });
      return {
        ok: true,
        status: 201,
        json: async () => ({ ok: true, message: { id: `srv_msg_${sentMessages.length}` } }),
      };
    }
    if (u.endsWith('/api/rooms')) {
      return {
        ok: true,
        status: 200,
        json: async () => ({ items: [{ id: 'group:100001', title: '测试群' }] }),
      };
    }
    return { ok: true, status: 200, json: async () => ({}) };
  };

  // Mock DSH agent + ctx
  const followups = [];
  const cancels = [];
  const registeredTools = new Map();
  const listeners = new Map();

  const mockAgent = {
    id: 'agent_fish_main',
    session: { id: 'sess_group_1', title: '群助手', meta: { cwd: tmp } },
    followup: async (msg) => {
      followups.push(msg);
    },
    cancel: async (reason) => {
      cancels.push(reason);
    },
    ctx: {
      tools: {
        register: (tool) => {
          registeredTools.set(tool.name, tool);
          return () => registeredTools.delete(tool.name);
        },
      },
    },
  };

  const routes = new Map();
  const mockCtx = {
    agents: {
      get: (id) => (id === 'sess_group_1' ? mockAgent : null),
      list: () => [mockAgent],
    },
    sessions: { flush: async () => {} },
    attachments: {
      admitPromptContent: async (parts) =>
        parts.map((p, idx) =>
          p.type === 'image' ? { ...p, attachment: { attachmentId: `att_${idx}` } } : p,
        ),
      imageHostPath: (att) => join(tmp, `${att.attachmentId}.webp`),
    },
    webServer: {
      register: (opt) => {
        routes.set(opt.path, opt.handler);
        return () => routes.delete(opt.path);
      },
    },
    on: (ev, fn) => {
      const list = listeners.get(ev) || [];
      list.push(fn);
      listeners.set(ev, list);
      return () => {};
    },
    effect: (fn) => fn(),
    get: () => undefined,
  };

  const store = new BridgeConfigStore({
    configFile: join(tmp, 'config.json'),
    seed: {
      enabled: true,
      dryRun: false,
      serverUrl: 'https://qy.example.com',
      botToken: 'qy_test_token',
      groupReplyMode: 'mention',
      batchWindowMs: 40,
      followUpCount: 2,
      followUpSeconds: 120,
      watchdogSeconds: 10,
      emojiPlaceholderEnabled: true,
      emojiMap: { 开心: emojiPath },
      imageRootDir: tmp,
      bindings: [
        {
          roomId: 'group:100001',
          type: 'group',
          sessionId: 'sess_group_1',
          enabled: true,
          gate: true,
          sendEnabled: true,
          receiveEnabled: true,
        },
      ],
    },
  });

  const adapter = new QingyuBotAdapter({
    ctx: mockCtx,
    configStore: store,
    inboxDir: join(tmp, 'inbox'),
    fetchImpl: mockFetch,
    WebSocketImpl: null,
  });
  adapter.botUid = 90001;
  adapter.botNickname = '小鱼';
  adapter.syncReplyGates();
  registerQingyuWebRoutes(mockCtx, adapter);

  // 1) 群聊「被点名后接着听几句」按群独立窗口测试
  {
    const t0 = 1_000_000;
    // 未点名普通群（无门槛）不接受
    assert.equal(
      adapter.evaluateTrigger('group:999999', { id: 'a0', text: '路人聊天' }, t0).accept,
      false,
    );
    // 点名后开启 2 条窗口
    const m1 = adapter.evaluateTrigger('group:999999', { id: 'a1', text: '@90001 在吗' }, t0);
    assert.equal(m1.accept, true);
    assert.equal(m1.mentioned, true);

    const f1 = adapter.evaluateTrigger('group:999999', { id: 'a2', text: '帮我看下这个' }, t0 + 1000);
    assert.equal(f1.accept, true);
    assert.equal(f1.mentioned, false);
    assert.equal(f1.fromFollowUp, true);

    const f2 = adapter.evaluateTrigger('group:999999', { id: 'a3', text: '还有这个' }, t0 + 2000);
    assert.equal(f2.accept, true);
    assert.equal(f2.fromFollowUp, true);

    // 第 3 条超额，退回只听点名
    const f3 = adapter.evaluateTrigger('group:999999', { id: 'a4', text: '第3条无关话' }, t0 + 3000);
    assert.equal(f3.accept, false);

    // 另一群不受影响
    assert.equal(
      adapter.evaluateTrigger('group:888888', { id: 'b1', text: '另一个群' }, t0 + 500).accept,
      false,
    );
    console.log('✓ 群聊被点名后接着听窗口（按群隔离）');
  }

  // 2) 连发攒批合并 + 收图原图落盘 + attachments 注入
  {
    adapter.handleIncomingFrame('group:100001', {
      id: 'm1',
      sender_uid: 10001,
      sender_nickname: '主人',
      text: '@90001 第一句',
      attachments: [{ id: 'med_in_1', kind: 'image', name: 'pic.png' }],
    });
    adapter.handleIncomingFrame('group:100001', {
      id: 'm2',
      sender_uid: 10001,
      sender_nickname: '主人',
      text: '第二句补充',
      attachments: [],
    });
    await new Promise((r) => setTimeout(r, 120));
    assert.equal(followups.length, 1, '短时间连发 2 条应合并为 1 次 followup');
    assert.ok(followups[0].content[0].text.includes('第一句'));
    assert.ok(followups[0].content[0].text.includes('第二句补充'));
    assert.equal(
      followups[0].content.filter((c) => c.type === 'image').length,
      1,
      '应带入 1 张多模态图片',
    );
    console.log('✓ 连发攒批合并 + 原图落盘与多模态图片注入');
  }

  // 3) 双向出站（DSH turn/end → 青屿）+ Markdown 贴纸 + [表情: 开心] 上传 + 轮次去重
  {
    const sess = mockAgent.session;
    adapter.onSessionEvent(sess, { type: 'turn/start' });
    adapter.onSessionEvent(sess, {
      type: 'user/message',
      data: { source: { kind: 'qingyu' } },
    });
    adapter.onSessionEvent(sess, {
      type: 'assistant/message',
      data: {
        turn: 7,
        message: {
          role: 'assistant',
          content: [{ type: 'text', text: '收到啦！![猫](cat.png) [表情: 开心]' }],
        },
      },
    });
    adapter.onSessionEvent(sess, {
      type: 'turn/end',
      data: { turn: 7, reason: { kind: 'completed' } },
    });
    // 重复 turn/end 不得重发
    adapter.onSessionEvent(sess, {
      type: 'turn/end',
      data: { turn: 7, reason: { kind: 'completed' } },
    });
    await new Promise((r) => setTimeout(r, 80));

    assert.equal(sentMessages.length, 1);
    assert.equal(sentMessages[0].body.text, '收到啦！');
    assert.equal(sentMessages[0].body.attachments.length, 2, 'Markdown 贴纸 + 表情映射应上传为 2 张图片附件');
    assert.equal(sentMessages[0].body.client_msg_id, 'dsh:sess_group_1:7');
    console.log('✓ DSH → 青屿双向同步 + Markdown 贴纸 + 表情映射 + 轮次去重');
  }

  // 4) 群聊回复门槛工具（qingyu_reply_gate）+ agent.cancel 真停轮
  {
    assert.ok(registeredTools.has('qingyu_reply_gate'), '应自动挂载 qingyu_reply_gate 工具');
    const gateTool = registeredTools.get('qingyu_reply_gate');

    // 模拟非点名群消息唤醒
    adapter.wakeState.set('sess_group_1', {
      at: Date.now(),
      roomId: 'group:100001',
      isGroup: true,
      mentioned: false,
      replyToId: 'm_other',
    });
    const res = await gateTool.execute({ reply: false, reason: '别人在聊天' });
    assert.equal(res.ok, true);
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(cancels.length, 1, '判定不回复时应下一 tick 调 agent.cancel 真停轮');

    // 本轮即使收到 turn/end 也不得发消息到青屿
    const beforeCount = sentMessages.length;
    adapter.onSessionEvent(mockAgent.session, {
      type: 'assistant/message',
      data: { turn: 8, message: { role: 'assistant', content: [{ type: 'text', text: '不该发' }] } },
    });
    adapter.onSessionEvent(mockAgent.session, {
      type: 'turn/end',
      data: { turn: 8, reason: { kind: 'completed' } },
    });
    await new Promise((r) => setTimeout(r, 50));
    assert.equal(sentMessages.length, beforeCount, '静默轮绝不外发');
    console.log('✓ 群聊回复门槛 + agent.cancel 真停轮 + 静默轮不外发');
  }

  // 5) 运行中排队补投 + 卡死看门狗释放
  {
    const sess = mockAgent.session;
    adapter.onSessionEvent(sess, { type: 'turn/start' });
    adapter.handleIncomingFrame('group:100001', {
      id: 'm_queued',
      sender_uid: 10001,
      sender_nickname: '主人',
      text: '@90001 排队中的消息',
      attachments: [],
    });
    await new Promise((r) => setTimeout(r, 80));
    assert.equal(followups.length, 1, '会话运行中不应强行插队');

    // 模拟超时卡死，触发看门狗
    adapter.lastActivityAt.set('sess_group_1', Date.now() - 20_000);
    adapter.runWatchdogTick(Date.now());
    await new Promise((r) => setTimeout(r, 60));
    assert.equal(followups.length, 2, '看门狗解锁后应自动补投排队中的消息');
    assert.ok(followups[1].content[0].text.includes('排队中的消息'));
    console.log('✓ 运行中排队补投 + 卡死看门狗自动恢复');
  }

  // 6) 控制路由与前端设置面板 lib/client.js 语法/注册自检
  {
    assert.ok(routes.has('/dsh-qingyu-bridge/state'));
    assert.ok(routes.has('/dsh-qingyu-bridge/save'));
    assert.ok(routes.has('/dsh-qingyu-bridge/test-send'));
    assert.ok(routes.has('/dsh-qingyu-bridge/receive'));

    const clientSrc = readFileSync(join(ROOT, 'lib', 'client.js'), 'utf8');
    let registeredSlot = null;
    const sandbox = {
      window: {
        __ModuleLoader__: {
          load: ({ id, factory }) => {
            assert.equal(id, 'dsh-plugin-chat');
            const mod = factory((dep) => {
              if (dep === 'react') {
                return {
                  createElement: () => null,
                  useState: (v) => [v, () => {}],
                  useEffect: () => {},
                  useCallback: (fn) => fn,
                };
              }
              throw new Error(`unexpected dep ${dep}`);
            });
            mod.apply({
              get: (name) =>
                name === 'slots'
                  ? {
                      inject: (_slot, fn) => fn(),
                      register: (meta, comp) => {
                        registeredSlot = { meta, comp };
                      },
                    }
                  : undefined,
            });
          },
        },
      },
      fetch: async () => ({ json: async () => ({ ok: true }) }),
    };
    vm.runInNewContext(clientSrc, sandbox);
    assert.ok(registeredSlot && registeredSlot.meta.id === 'qingyu-bridge');
    assert.equal(registeredSlot.meta.label(), '青屿 IM');
    console.log('✓ /dsh-qingyu-bridge/* 控制路由 + lib/client.js 前端面板注册通过');
  }

  // 7) agent-id 直连会话 + 非白名单工具白名单拦截（防止 10003 拿到主会话全部工具）
  {
    const bridgeCalls = [];
    const adapter2 = new QingyuBotAdapter({
      ctx: mockCtx,
      bridgeBaseUrl: 'http://127.0.0.1:18790/v1',
      bridgeApiKey: 'k',
      configStore: new BridgeConfigStore({
        configFile: join(tmp, 'config2.json'),
        seed: {
          enabled: true,
          serverUrl: 'https://qy.example.com',
          botToken: 'qy_test_token',
          whitelist: '10001',
          nonWhitelistTools: 'web_search',
          batchWindowMs: 0,
          bindings: [
            {
              roomId: 'group:100001',
              type: 'group',
              sessionId: 'agent_fish_main', // 直接按 agent-id 绑定
              enabled: true,
              gate: true,
              sendEnabled: true,
              receiveEnabled: true,
            },
          ],
        },
      }),
      inboxDir: join(tmp, 'inbox2'),
      fetchImpl: async (url, init = {}) => {
        if (String(url).includes('/chat/completions')) {
          bridgeCalls.push({ url: String(url), headers: init.headers });
          return {
            ok: true,
            status: 200,
            json: async () => ({ choices: [{ message: { content: '受限回复' } }] }),
          };
        }
        return mockFetch(url, init);
      },
      WebSocketImpl: null,
    });
    adapter2.botUid = 90001;
    const beforeFollowups = followups.length;

    // 1) 白名单 10001 可通过 agent-id 直连绑定会话
    adapter2.handleIncomingFrame('group:100001', {
      id: 'm_owner_ag',
      sender_uid: 10001,
      sender_nickname: '主人',
      text: '@90001 用 agent-id 叫你',
      attachments: [],
    });
    await new Promise((r) => setTimeout(r, 40));
    assert.equal(followups.length, beforeFollowups + 1, '白名单应通过 agent-id 直连主会话');

    // 2) 非白名单 10003 绝不能进入全权限绑定会话，应转入受限桥并带 x-qingyu-allowed-tools=web_search
    adapter2.handleIncomingFrame('group:100001', {
      id: 'm_friend_10003',
      sender_uid: 10003,
      sender_nickname: '好友10003',
      text: '@90001 帮我查天气',
      attachments: [],
    });
    await new Promise((r) => setTimeout(r, 40));
    assert.equal(followups.length, beforeFollowups + 1, '非白名单 10003 严禁进入主人全权限绑定会话');
    assert.equal(bridgeCalls.length, 1, '非白名单 10003 应自动分流到受限桥');
    assert.equal(bridgeCalls[0].headers['x-qingyu-trusted'], '0');
    assert.equal(bridgeCalls[0].headers['x-qingyu-allowed-tools'], 'web_search');
    assert.equal(bridgeCalls[0].headers['x-qingyu-session-key'], 'qingyu:group:100001:10003');
    adapter2.stop();
    console.log('✓ agent-id 直连会话 + 非白名单工具白名单防线（10003 仅 web_search）');
  }

  adapter.stop();
  console.log('\n青屿双向桥接插件全部 7 组核心测试通过！');
} finally {
  rmSync(tmp, { recursive: true, force: true });
}
