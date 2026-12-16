/**
 * 青屿 IM v2.3 全功能双向 DSH Bot 适配器（零外部依赖，Node 22+ 原生 WebSocket & fetch）
 *
 * 核心能力（融合 dsh-qq-link 全套交互机制 + 青屿原生 WS/媒体/转写协议）：
 * 1. 多房间 ↔ 指定 DSH 已有会话绑定（私聊/群聊独立绑定，互不串话；未绑定房间兼容白名单内置桥）
 * 2. 双向实时互通（青屿 → DSH via agent.followup；DSH → 青屿 via session/event turn/end）
 * 3. 安全默认（总开关 / 试运行只记账 / 一键测试发送）
 * 4. 双向图片 + 原图落盘（保留 GIF）+ Markdown 贴纸 + `[表情: 名称]` 映射
 * 5. 群聊「被点名后接着听几句」窗口（按群独立计条+计时）
 * 6. 群聊「回复门槛工具 qingyu_reply_gate + 下一 tick agent.cancel 真停轮省 Token」
 * 7. 连发攒批防抖合并 + 运行中排队补投 + 卡死看门狗
 * 8. 语音转文字双通道（青屿 /api/transcribe + 本机自定义 ASR 命令兜底）
 */

import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { basename } from 'node:path';

import { BridgeConfigStore, INBOX_DIR, normalizeBridgeConfig } from './config-store.js';
import {
  detectImageMime,
  downloadQingyuImage,
  resolveOutgoingImages,
  transcribeVoiceDualChannel,
  uploadQingyuImage,
} from './media-helper.js';

const WAKE_WINDOW_MS = 10 * 60 * 1000;
const PIGGYBACK_SOURCE_KINDS = new Set([
  'runtime-context',
  'time-context',
  'system-reminder',
  'context-injection',
]);

export function normalizeEndpoints(rawServerUrl) {
  const trimmed = String(rawServerUrl ?? '').trim();
  if (!trimmed) return null;
  const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(trimmed)
    ? trimmed
    : `https://${trimmed}`;
  try {
    const parsed = new URL(withScheme);
    let httpScheme = 'https:';
    let wsScheme = 'wss:';
    if (parsed.protocol === 'http:' || parsed.protocol === 'ws:') {
      httpScheme = 'http:';
      wsScheme = 'ws:';
    }
    const apiBase = `${httpScheme}//${parsed.host}`;
    const wsPath = parsed.pathname && parsed.pathname !== '/' ? parsed.pathname : '/ws';
    const wsUrl = `${wsScheme}//${parsed.host}${wsPath}`;
    return { apiBase, wsUrl };
  } catch {
    return null;
  }
}

export function parseWhitelist(raw) {
  const set = new Set();
  if (Array.isArray(raw)) {
    for (const item of raw) {
      const n = Number(item);
      if (Number.isInteger(n) && n > 0) set.add(n);
    }
    return set;
  }
  const text = String(raw ?? '').trim();
  if (!text) return set;
  for (const part of text.split(/[,，\s]+/)) {
    const n = Number(part.trim());
    if (Number.isInteger(n) && n > 0) set.add(n);
  }
  return set;
}

function extractAssistantText(message) {
  if (!message || message.role !== 'assistant') return '';
  if (typeof message.content === 'string') return message.content.trim();
  if (!Array.isArray(message.content)) return '';
  return message.content
    .filter((p) => p && p.type === 'text' && typeof p.text === 'string')
    .map((p) => p.text)
    .join('')
    .trim();
}

function extractAssistantImageBlocks(message) {
  if (!message || !Array.isArray(message.content)) return [];
  return message.content.filter((p) => p && p.type === 'image');
}

function shortId(id) {
  const s = String(id || '');
  return s.length > 14 ? `${s.slice(0, 8)}…${s.slice(-4)}` : s;
}

export class QingyuBotAdapter {
  /**
   * @param {{
   *   ctx?: any;
   *   configStore?: BridgeConfigStore;
   *   serverUrl?: string;
   *   botToken?: string;
   *   bridgeBaseUrl?: string;
   *   bridgeApiKey?: string;
   *   whitelist?: string | number[];
   *   groupReplyMode?: 'mention' | 'all';
   *   inboxDir?: string;
   *   version?: string;
   *   fetchImpl?: typeof fetch;
   *   WebSocketImpl?: typeof WebSocket;
   *   logger?: any;
   * }} options
   */
  constructor(options = {}) {
    this.ctx = options.ctx || null;
    this.version = String(options.version || '0.5.0');
    this.inboxDir = options.inboxDir ?? INBOX_DIR;
    this.bridgeBaseUrl = String(options.bridgeBaseUrl ?? '').replace(/\/+$/, '');
    this.bridgeApiKey = String(options.bridgeApiKey ?? '');
    this.logger = options.logger || null;
    this.fetchImpl = options.fetchImpl || fetch;
    this.WebSocketImpl = options.WebSocketImpl || (typeof WebSocket === 'function' ? WebSocket : null);

    if (options.configStore) {
      this.configStore = options.configStore;
    } else {
      const seed = {
        enabled: Boolean(options.serverUrl && options.botToken),
        serverUrl: options.serverUrl || '',
        botToken: options.botToken || '',
        whitelist: options.whitelist ?? '10001',
        groupReplyMode: options.groupReplyMode === 'all' ? 'all' : 'mention',
      };
      this.configStore = {
        configFile: '(memory)',
        _cfg: normalizeBridgeConfig({}, seed),
        read() {
          return this._cfg;
        },
        write(patch) {
          this._cfg = normalizeBridgeConfig({ ...this._cfg, ...patch }, seed);
          return this._cfg;
        },
      };
    }

    this.apiBase = '';
    this.wsUrl = '';
    this.botUid = 0;
    this.botNickname = 'DSH';
    this.connected = false;
    this.lastError = '';
    this.ws = null;
    this.stopped = false;
    this.reconnectAttempt = 0;
    this.reconnectTimer = null;
    this.pingTimer = null;
    this.watchdogTimer = null;

    /** @type {Array<{ ts: number; time: string; text: string }>} */
    this.logs = [];
    /** @type {Set<string>} */
    this.handledMsgIds = new Set();
    /** @type {Set<string>} Bot 自己发出去的消息 id（用于识别群聊「引用回复 Bot」） */
    this.sentBotMsgIds = new Set();
    /** @type {Map<string, Promise<void>>} 非绑定房间内置桥串行队列 */
    this.sessionQueues = new Map();
    /** @type {Map<string, Array<{ role: string; content: string }>>} */
    this.sessionHistory = new Map();

    // ── 群聊被点名后「接着听几句」窗口（按群 roomId 独立记录） ──
    /** @type {Map<string, { remaining: number; expiresAt: number }>} */
    this.followUpWindows = new Map();

    // ── 连发攒批 + 运行中排队补投 ──
    /** @type {Map<string, { items: any[]; timer: any }>} */
    this.batchBuffers = new Map();
    /** @type {Map<string, Array<{ roomId: string; binding: any; items: any[] }>>} */
    this.deferredBySession = new Map();

    // ── DSH 会话事件双向同步状态（按 sessionId 隔离） ──
    /** @type {Map<string, { turn: number; text: string; imageBlocks: any[] }>} */
    this.turnOutputs = new Map();
    /** @type {Set<string>} `${sid}:${turn}` */
    this.sentTurns = new Set();
    /** @type {Map<string, number>} sid -> turn start timestamp */
    this.runningTurns = new Map();
    /** @type {Map<string, number>} sid -> last session/event timestamp */
    this.lastActivityAt = new Map();
    /** @type {Map<string, { at: number; roomId: string; isGroup: boolean; mentioned: boolean; replyToId: string }>} */
    this.wakeState = new Map();
    /** @type {Map<string, number>} sid -> wake tail expiresAt */
    this.wakeTail = new Map();
    /** @type {Map<string, string>} sid -> first user/message source kind */
    this.turnOrigin = new Map();
    /** @type {Map<string, boolean>} sid -> whether this turn saw a qingyu message */
    this.turnHadQingyu = new Map();
    /** @type {Set<string>} sid marked silent by qingyu_reply_gate */
    this.silentTurns = new Set();

    // ── 原图路径映射（attachmentId / hostPath -> original inbox localPath） ──
    /** @type {Map<string, string>} */
    this.receivedImageMap = new Map();

    // ── 群聊回复门槛工具注册句柄（sid -> { agent, off }） ──
    /** @type {Map<string, { agent: any; off: Function }>} */
    this.gateHandles = new Map();
    /** @type {Array<Function>} */
    this.hostDisposers = [];

    this.#syncEndpointsFromConfig();
  }

  get config() {
    return this.configStore.read();
  }

  log(text) {
    const now = Date.now();
    const d = new Date(now);
    const pad = (n) => String(n).padStart(2, '0');
    const time = `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
    this.logs.push({ ts: now, time, text: String(text) });
    while (this.logs.length > 150) this.logs.shift();
    this.logger?.info?.(`[qingyu-bot] ${text}`);
  }

  #syncEndpointsFromConfig() {
    const cfg = this.config;
    const ep = normalizeEndpoints(cfg.serverUrl);
    if (ep) {
      this.apiBase = ep.apiBase;
      this.wsUrl = ep.wsUrl;
    } else {
      this.apiBase = '';
      this.wsUrl = '';
    }
  }

  start() {
    this.stopped = false;
    this.#mountHostListeners();
    this.#startWatchdog();
    this.syncReplyGates();

    const cfg = this.config;
    this.#syncEndpointsFromConfig();
    if (!cfg.enabled) {
      this.log('总开关当前为关闭状态，暂不连接青屿（可在设置页开启）');
      return;
    }
    if (!this.wsUrl || !cfg.botToken) {
      this.log('尚未配置服务器地址或 Bot Token，等待配置后连接');
      return;
    }
    this.#connect();
  }

  stop() {
    this.stopped = true;
    this.#clearTimers();
    if (this.watchdogTimer) {
      clearInterval(this.watchdogTimer);
      this.watchdogTimer = null;
    }
    for (const buf of this.batchBuffers.values()) {
      if (buf.timer) clearTimeout(buf.timer);
    }
    this.batchBuffers.clear();
    this.#closeSocket('plugin stopped');
    for (const handle of this.gateHandles.values()) {
      try {
        handle.off?.();
      } catch {
        /* ignore */
      }
    }
    this.gateHandles.clear();
    for (const dispose of this.hostDisposers) {
      try {
        dispose?.();
      } catch {
        /* ignore */
      }
    }
    this.hostDisposers = [];
  }

  /** 保存配置并按需热重载连接与群门槛工具。 */
  saveConfig(patch = {}) {
    const prev = this.config;
    const next = this.configStore.write(patch);
    this.#syncEndpointsFromConfig();
    this.syncReplyGates();

    const connChanged =
      prev.serverUrl !== next.serverUrl ||
      prev.botToken !== next.botToken ||
      prev.enabled !== next.enabled;

    if (connChanged) {
      this.#clearTimers();
      this.#closeSocket('config updated');
      this.reconnectAttempt = 0;
      if (!this.stopped && next.enabled && this.wsUrl && next.botToken) {
        this.log('配置已更新，正在重新连接青屿服务端…');
        this.#connect();
      } else if (!next.enabled) {
        this.log('总开关已关闭，已断开青屿连接');
      }
    } else {
      this.log('配置已保存并热生效');
    }
    return next;
  }

  #mountHostListeners() {
    if (!this.ctx || typeof this.ctx.on !== 'function' || this.hostDisposers.length > 0) return;
    try {
      const offEvent = this.ctx.on('session/event', (session, event) => {
        try {
          this.onSessionEvent(session, event);
        } catch (err) {
          this.log(`处理 session/event 出错：${err?.message ?? err}`);
        }
      });
      if (typeof offEvent === 'function') this.hostDisposers.push(offEvent);
    } catch {
      /* ignore */
    }
    for (const evName of ['agent/created', 'agent/disposed']) {
      try {
        const off = this.ctx.on(evName, () => {
          try {
            this.syncReplyGates();
          } catch {
            /* ignore */
          }
        });
        if (typeof off === 'function') this.hostDisposers.push(off);
      } catch {
        /* ignore */
      }
    }
  }

  #startWatchdog() {
    if (this.watchdogTimer) clearInterval(this.watchdogTimer);
    this.watchdogTimer = setInterval(() => {
      this.runWatchdogTick();
      this.syncReplyGates();
    }, 15_000);
    if (typeof this.watchdogTimer.unref === 'function') {
      this.watchdogTimer.unref();
    }
  }

  /** 看门狗检测：长期无事件的卡死轮次自动解锁并补投排队消息。 */
  runWatchdogTick(now = Date.now()) {
    const secs = this.config.watchdogSeconds;
    if (!secs || secs <= 0) return;
    const limitMs = secs * 1000;
    for (const [sid, startedAt] of [...this.runningTurns.entries()]) {
      const last = this.lastActivityAt.get(sid) ?? startedAt;
      if (now - last > limitMs) {
        this.log(`看门狗：会话 ${shortId(sid)} 已安静超过 ${secs}s，自动释放占用并尝试解除卡死`);
        this.runningTurns.delete(sid);
        this.lastActivityAt.delete(sid);
        const agent = this.#findAgent(sid);
        if (agent && typeof agent.cancel === 'function') {
          try {
            Promise.resolve(agent.cancel({ kind: 'timeout' })).catch(() => {});
          } catch {
            /* ignore */
          }
        }
        void this.#flushDeferredForSession(sid);
      }
    }
  }

  #clearTimers() {
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.pingTimer) {
      clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }

  #closeSocket(reason) {
    this.connected = false;
    if (this.ws) {
      const sock = this.ws;
      this.ws = null;
      try {
        sock.close(1000, reason);
      } catch {
        /* ignore */
      }
    }
  }

  #connect() {
    if (this.stopped || !this.config.enabled) return;
    this.#clearTimers();

    if (typeof this.WebSocketImpl !== 'function') {
      this.lastError = '当前 Node 运行时不支持 WebSocket（需 Node 22+）';
      this.log(this.lastError);
      return;
    }
    if (!this.wsUrl || !this.config.botToken) return;

    let socket;
    try {
      socket = new this.WebSocketImpl(this.wsUrl);
    } catch (err) {
      this.lastError = `创建 WebSocket 失败：${err?.message ?? err}`;
      this.log(this.lastError);
      this.#scheduleReconnect();
      return;
    }

    this.ws = socket;

    socket.addEventListener('open', () => {
      if (this.ws !== socket) return;
      socket.send(JSON.stringify({ type: 'auth', token: this.config.botToken }));
    });

    socket.addEventListener('message', (event) => {
      if (this.ws !== socket) return;
      let frame;
      try {
        frame = JSON.parse(String(event.data));
      } catch {
        return;
      }

      if (frame.type === 'auth.ok') {
        this.reconnectAttempt = 0;
        this.connected = true;
        this.lastError = '';
        this.botUid = Number(frame.uid || 0);
        this.log(`已连接青屿服务端：${this.wsUrl}（Bot UID=${this.botUid}）`);
        this.#startHeartbeat();
        void this.#fetchMyProfile();
      } else if (frame.type === 'auth.error') {
        this.connected = false;
        this.lastError = `鉴权失败：${frame.error || 'Token 无效'}`;
        this.log(this.lastError);
        this.#closeSocket('auth error');
      } else if (frame.type === 'profile.sync' && frame.user && Number(frame.user.uid) === this.botUid) {
        if (frame.user.nickname) this.botNickname = String(frame.user.nickname);
      } else if (frame.type === 'msg.new' && frame.message) {
        this.handleIncomingFrame(frame.room_id || frame.message.room_id, frame.message);
      }
    });

    socket.addEventListener('close', (ev) => {
      if (this.ws !== socket) return;
      this.ws = null;
      this.connected = false;
      this.#clearTimers();
      if (ev?.code === 4001) {
        this.lastError = 'Bot Token 已失效（4001），请在青屿客户端重新签发';
        this.log(this.lastError);
        return;
      }
      if (!this.stopped && this.config.enabled) {
        this.#scheduleReconnect();
      }
    });

    socket.addEventListener('error', () => {
      // close 事件接管重连
    });
  }

  #startHeartbeat() {
    if (this.pingTimer) clearInterval(this.pingTimer);
    this.pingTimer = setInterval(() => {
      if (this.ws && this.ws.readyState === 1) {
        this.ws.send(JSON.stringify({ type: 'ping' }));
      }
    }, 25_000);
    if (typeof this.pingTimer.unref === 'function') {
      this.pingTimer.unref();
    }
  }

  #scheduleReconnect() {
    if (this.stopped || !this.config.enabled) return;
    const delayMs = Math.min(1000 * Math.pow(1.6, this.reconnectAttempt), 15_000);
    this.reconnectAttempt += 1;
    this.reconnectTimer = setTimeout(() => this.#connect(), delayMs);
    if (typeof this.reconnectTimer.unref === 'function') {
      this.reconnectTimer.unref();
    }
  }

  async #fetchMyProfile() {
    if (!this.apiBase || !this.config.botToken) return;
    try {
      const res = await this.fetchImpl(`${this.apiBase}/api/me`, {
        headers: { Authorization: `Bearer ${this.config.botToken}` },
        signal: AbortSignal.timeout(8_000),
      });
      if (!res.ok) return;
      const data = await res.json();
      if (data?.nickname) this.botNickname = String(data.nickname);
      if (data?.uid) this.botUid = Number(data.uid);
    } catch {
      /* ignore */
    }
  }

  async fetchRoomsList() {
    if (!this.apiBase || !this.config.botToken) return [];
    try {
      const res = await this.fetchImpl(`${this.apiBase}/api/rooms`, {
        headers: { Authorization: `Bearer ${this.config.botToken}` },
        signal: AbortSignal.timeout(8_000),
      });
      if (!res.ok) return [];
      const data = await res.json();
      return Array.isArray(data?.items) ? data.items : [];
    } catch {
      return [];
    }
  }

  listLiveSessions() {
    const out = [];
    try {
      const agents = this.ctx?.agents?.list?.() ?? [];
      for (const a of agents) {
        const sid = String(a?.session?.id ?? a?.id ?? '').trim();
        const agentId = String(a?.id ?? a?.agentId ?? a?.meta?.agentId ?? '').trim();
        if (!sid && !agentId) continue;
        let title = '';
        try {
          title =
            String(
              a?.session?.title ??
                this.ctx?.sessions?.getTitle?.(sid) ??
                a?.meta?.title ??
                '',
            ).trim();
        } catch {
          /* ignore */
        }
        out.push({
          id: sid || agentId,
          agentId: agentId && agentId !== sid ? agentId : '',
          title: title || shortId(sid || agentId),
          running: this.runningTurns.has(sid || agentId),
        });
      }
    } catch {
      /* ignore */
    }
    return out;
  }

  /** 支持按 DSH sessionId 或 agent-id 直连已有会话。 */
  #findAgent(idOrAgentId) {
    const target = String(idOrAgentId || '').trim();
    if (!target || !this.ctx?.agents) return null;
    try {
      const direct = this.ctx.agents.get?.(target);
      if (direct) return direct;
      const list = this.ctx.agents.list?.() ?? [];
      for (const a of list) {
        if (
          String(a?.session?.id ?? '') === target ||
          String(a?.id ?? '') === target ||
          String(a?.agentId ?? '') === target ||
          String(a?.meta?.agentId ?? '') === target
        ) {
          return a;
        }
      }
    } catch {
      /* ignore */
    }
    return null;
  }

  #findBindingByRoom(roomId) {
    const target = String(roomId || '').trim();
    return (
      (this.config.bindings || []).find((b) => b.enabled && b.roomId === target) || null
    );
  }

  #findBindingBySession(sessionId, agent = null) {
    const candidates = new Set();
    if (sessionId) candidates.add(String(sessionId).trim());
    if (agent) {
      for (const v of [agent?.session?.id, agent?.id, agent?.agentId, agent?.meta?.agentId]) {
        if (v) candidates.add(String(v).trim());
      }
    } else if (sessionId) {
      const live = this.#findAgent(sessionId);
      if (live) {
        for (const v of [live?.session?.id, live?.id, live?.agentId, live?.meta?.agentId]) {
          if (v) candidates.add(String(v).trim());
        }
      }
    }
    return (
      (this.config.bindings || []).find(
        (b) => b.enabled && b.sessionId && candidates.has(String(b.sessionId).trim()),
      ) || null
    );
  }

  // ── 群聊触发判定（含被点名后「接着听几句」窗口） ──

  #isMentionedOrReplied(msg) {
    const text = String(msg?.text ?? '');
    if (this.botUid && text.includes(`@${this.botUid}`)) return true;
    if (this.botNickname && text.includes(this.botNickname)) return true;
    if (msg?.reply_to_id && this.sentBotMsgIds.has(String(msg.reply_to_id))) return true;
    return false;
  }

  /**
   * 判定入站消息是否应该触发处理，并维护群聊「被点名后接着听几句」窗口。
   * 返回 { accept: boolean, mentioned: boolean, fromFollowUp: boolean }
   */
  evaluateTrigger(roomId, msg, now = Date.now()) {
    const cfg = this.config;
    const isGroup = String(roomId).startsWith('group:');
    if (!isGroup) {
      return { accept: true, mentioned: true, fromFollowUp: false };
    }

    const mentioned = this.#isMentionedOrReplied(msg);
    if (mentioned) {
      if (cfg.followUpCount > 0 && cfg.followUpSeconds > 0) {
        this.followUpWindows.set(roomId, {
          remaining: cfg.followUpCount,
          expiresAt: now + cfg.followUpSeconds * 1000,
        });
      } else {
        this.followUpWindows.delete(roomId);
      }
      return { accept: true, mentioned: true, fromFollowUp: false };
    }

    // 检查是否在「被点名后接着听」窗口内
    const win = this.followUpWindows.get(roomId);
    if (win) {
      if (win.remaining > 0 && now < win.expiresAt) {
        win.remaining -= 1;
        if (win.remaining <= 0) this.followUpWindows.delete(roomId);
        // 接听期间的消息不算点名，不重算条数
        return { accept: true, mentioned: false, fromFollowUp: true };
      }
      this.followUpWindows.delete(roomId);
    }

    // 若开启了群聊全收模式，或该群绑定开启了「回复门槛」（交给 AI 判断接不接）
    const binding = this.#findBindingByRoom(roomId);
    if (cfg.groupReplyMode === 'all' || (binding && binding.gate)) {
      return { accept: true, mentioned: false, fromFollowUp: false };
    }

    return { accept: false, mentioned: false, fromFollowUp: false };
  }

  // ── 入站处理：去重 → 触发判定 → 攒批合并 ──

  handleIncomingFrame(roomId, msg) {
    const cfg = this.config;
    if (!cfg.enabled) return;
    if (!roomId || !msg || !msg.id) return;
    if (msg.revoked || msg.deleted_at) return;
    if (this.botUid && Number(msg.sender_uid) === this.botUid) return;
    if (this.handledMsgIds.has(msg.id)) return;

    const binding = this.#findBindingByRoom(roomId);
    if (binding && !binding.receiveEnabled) return;

    const trigger = this.evaluateTrigger(roomId, msg);
    if (!trigger.accept) return;

    this.handledMsgIds.add(msg.id);
    if (this.handledMsgIds.size > 1500) {
      const first = this.handledMsgIds.values().next().value;
      if (first) this.handledMsgIds.delete(first);
    }

    const entry = { msg, trigger };
    const windowMs = cfg.batchWindowMs;
    if (windowMs <= 0) {
      void this.#dispatchBatch(roomId, [entry]);
      return;
    }

    let buf = this.batchBuffers.get(roomId);
    if (!buf) {
      buf = { items: [], timer: null };
      this.batchBuffers.set(roomId, buf);
    }
    buf.items.push(entry);
    if (buf.timer) clearTimeout(buf.timer);
    buf.timer = setTimeout(() => {
      const ready = this.batchBuffers.get(roomId);
      this.batchBuffers.delete(roomId);
      if (ready && ready.items.length > 0) {
        void this.#dispatchBatch(roomId, ready.items);
      }
    }, windowMs);
    if (typeof buf.timer.unref === 'function') buf.timer.unref();
  }

  async #dispatchBatch(roomId, entries) {
    const wl = parseWhitelist(this.config.whitelist);
    const allTrusted = entries.every((e) => {
      const uid = Number(e.msg?.sender_uid || 0);
      return wl.size === 0 || wl.has(uid);
    });

    const binding = this.#findBindingByRoom(roomId);
    if (binding && binding.sessionId) {
      if (!allTrusted && !binding.allowNonWhitelist) {
        const senderUid = Number(entries[entries.length - 1]?.msg?.sender_uid || 0);
        this.log(
          `安全拦截：非白名单 UID(${senderUid}) 禁止直连全权限绑定会话 ${shortId(binding.sessionId)}，自动转入受限工具隔离会话（仅允许: ${this.config.nonWhitelistTools || '无工具'}）`,
        );
      } else {
        const agent = this.#findAgent(binding.sessionId);
        const sid = String(agent?.session?.id || binding.sessionId);
        // 如果绑定的 DSH 会话当前正在跑一轮，先排队等它 turn/end 再补投，绝不劈断正在说的话
        if (this.runningTurns.has(sid)) {
          const list = this.deferredBySession.get(sid) ?? [];
          list.push({ roomId, binding, items: entries });
          this.deferredBySession.set(sid, list);
          this.log(`会话 ${shortId(sid)} 正在运行，${entries.length} 条新消息已排队待本轮结束后补投`);
          return;
        }
        const injected = await this.#injectIntoBoundSession(roomId, binding, entries);
        if (injected) return;
        this.log(
          `绑定会话 ${shortId(binding.sessionId)} 未在运行，${this.bridgeBaseUrl ? '回退到内置桥处理' : '跳过本次消息'}`,
        );
      }
    }

    if (!this.bridgeBaseUrl) return;
    // 回退/非白名单隔离路径：按白名单上下文隔离 + 工具白名单限制
    const lastMsg = entries[entries.length - 1].msg;
    const senderUid = Number(lastMsg.sender_uid || 0);
    const trusted = allTrusted;
    const sessionKey = trusted ? `qingyu:owner:${roomId}` : `qingyu:${roomId}:${senderUid}`;

    const prev = this.sessionQueues.get(sessionKey) ?? Promise.resolve();
    const task = prev
      .catch(() => undefined)
      .then(() => this.#handleViaBridge(roomId, entries, sessionKey, trusted));
    this.sessionQueues.set(sessionKey, task);
  }

  async #flushDeferredForSession(sessionId) {
    const queued = this.deferredBySession.get(sessionId);
    if (!queued || queued.length === 0) return;
    if (this.runningTurns.has(sessionId)) return;
    const next = queued.shift();
    if (queued.length === 0) this.deferredBySession.delete(sessionId);
    if (!next) return;
    await this.#injectIntoBoundSession(next.roomId, next.binding, next.items);
  }

  async #buildInboundPayload(roomId, entries) {
    const cfg = this.config;
    const isGroup = String(roomId).startsWith('group:');
    const lines = [];
    /** @type {Array<{ base64: string; mime: string; ext: string; localPath: string; bytesLen: number }>} */
    const images = [];
    const maxImgs = cfg.maxImagesPerMsg;
    const maxBytes = cfg.maxImageMb * 1024 * 1024;
    let skippedImages = 0;

    for (const { msg } of entries) {
      let text = String(msg.text ?? '').trim();
      const atts = Array.isArray(msg.attachments) ? msg.attachments : [];

      // 语音转文字（双通道）
      for (const att of atts) {
        if (att && att.kind === 'voice' && att.id) {
          const transcript = await transcribeVoiceDualChannel({
            apiBase: this.apiBase,
            botToken: this.config.botToken,
            mediaId: att.id,
            voiceAsrCommand: cfg.voiceAsrCommand,
            fetchImpl: this.fetchImpl,
          });
          if (transcript) {
            text = text ? `${text}\n[语音转文字] ${transcript}` : `[语音转文字] ${transcript}`;
          } else if (!text) {
            text = '[收到一条语音消息，未能转写]';
          }
        }
      }

      // 收图（原图落盘 + 多模态）
      for (const att of atts) {
        if (!att || !att.id) continue;
        if (att.kind === 'image') {
          if (!cfg.receiveImages) {
            text = text ? `${text} [图片]` : '[图片]';
            continue;
          }
          if (images.length >= maxImgs) {
            skippedImages += 1;
            continue;
          }
          try {
            const img = await downloadQingyuImage({
              apiBase: this.apiBase,
              botToken: this.config.botToken,
              mediaId: att.id,
              maxBytes,
              inboxDir: this.inboxDir,
              fetchImpl: this.fetchImpl,
            });
            images.push({
              base64: img.base64,
              mime: img.mime,
              ext: img.ext,
              localPath: img.localPath,
              bytesLen: img.bytes.length,
            });
          } catch (err) {
            skippedImages += 1;
            this.log(`拉取图片 ${att.id} 失败：${err?.message ?? err}`);
          }
        } else if (att.kind !== 'voice') {
          const label = `[文件: ${att.name || att.id}]`;
          text = text ? `${text} ${label}` : label;
        }
      }

      if (!text && images.length > 0) {
        text = '（发来了图片，没有配字）';
      }
      if (!text) continue;

      const senderName = String(msg.sender_nickname || msg.sender_name || '').trim();
      const senderUid = msg.sender_uid ?? '?';
      const prefix = isGroup
        ? `${senderName || `UID ${senderUid}`}（${senderUid}）：`
        : '';
      lines.push(`${prefix}${text}`);
    }

    let body = lines.join('\n').trim();
    if (images.length > 0) {
      const desc = images
        .map(
          (img, idx) =>
            `第${idx + 1}张 ${Math.max(1, Math.round(img.bytesLen / 1024))}KB` +
            (img.localPath ? `，原图路径 ${img.localPath}` : ''),
        )
        .join('；');
      const skipNote = skippedImages > 0 ? `；另有 ${skippedImages} 张未拉取` : '';
      body += `\n（附 ${images.length} 张图片：${desc}${skipNote}）`;
    } else if (skippedImages > 0 && !body) {
      body = `（对方发来 ${skippedImages} 张图片，但未能拉取）`;
    }

    return { body: body.trim(), images };
  }

  async #injectIntoBoundSession(roomId, binding, entries) {
    const agent = this.#findAgent(binding.sessionId);
    if (!agent || typeof agent.followup !== 'function') return false;

    const { body, images } = await this.#buildInboundPayload(roomId, entries);
    if (!body && images.length === 0) return true;

    const isGroup = String(roomId).startsWith('group:');
    const anyMentioned = entries.some((e) => e.trigger.mentioned);
    const lastMsg = entries[entries.length - 1].msg;
    const header = isGroup ? `[青屿群聊 ${roomId}]` : `[青屿私聊 ${roomId}]`;

    let promptText = `${header}\n${body}`;
    if (isGroup && binding.gate && !anyMentioned) {
      promptText +=
        '\n\n（系统提示：当前群开启了回复门槛。如果上述消息不是在跟你说话、无需你接话，请先调用工具 qingyu_reply_gate 并传入 {"reply": false, "reason": "..."} 直接跳过本轮。）';
    }

    /** @type {any[]} */
    let content = [{ type: 'text', text: promptText }];
    if (images.length > 0) {
      const attachmentsSvc = this.ctx?.attachments ?? this.ctx?.get?.('attachments');
      if (attachmentsSvc && typeof attachmentsSvc.admitPromptContent === 'function') {
        try {
          const pending = content.concat(
            images.map((img, i) => ({
              type: 'image',
              data: img.base64,
              mediaType: img.mime,
              name: `qingyu-${lastMsg.id}-${i + 1}.${img.ext}`,
            })),
          );
          content = await attachmentsSvc.admitPromptContent(pending);
          const admittedImgs = content.filter((x) => x && x.type === 'image' && x.attachment);
          for (let i = 0; i < admittedImgs.length && i < images.length; i += 1) {
            const origPath = images[i].localPath;
            if (!origPath) continue;
            const attId = admittedImgs[i].attachment?.attachmentId;
            if (attId) this.receivedImageMap.set(String(attId), origPath);
            try {
              const hostPath = attachmentsSvc.imageHostPath?.(admittedImgs[i].attachment);
              if (hostPath) this.receivedImageMap.set(String(hostPath), origPath);
            } catch {
              /* ignore */
            }
          }
        } catch (err) {
          this.log(`图片交给 DSH attachments 失败，降级为纯文本：${err?.message ?? err}`);
          content = [{ type: 'text', text: promptText }];
        }
      }
    }

    const sid = String(agent?.session?.id || binding.sessionId);
    this.wakeState.set(sid, {
      at: Date.now(),
      roomId,
      isGroup,
      mentioned: anyMentioned,
      replyToId: String(lastMsg.id || ''),
    });

    try {
      await agent.followup({
        id: `qy_${randomUUID()}`,
        role: 'user',
        content,
        source: { kind: 'qingyu', roomId },
      });
      try {
        await this.ctx?.sessions?.flush?.(agent.session);
      } catch {
        /* ignore */
      }
      this.log(
        `青屿 → DSH(${shortId(sid)})：转入 ${entries.length} 条消息` +
          (images.length ? `（含 ${images.length} 张图）` : '') +
          `：「${body.slice(0, 48)}${body.length > 48 ? '…' : ''}」`,
      );
      return true;
    } catch (err) {
      this.log(`agent.followup 失败：${err?.message ?? err}`);
      return false;
    }
  }

  async #handleViaBridge(roomId, entries, sessionKey, trusted) {
    const { body } = await this.#buildInboundPayload(roomId, entries);
    if (!body) return;

    const history = this.sessionHistory.get(sessionKey) ?? [];
    history.push({ role: 'user', content: body });
    while (history.length > 20) history.shift();
    this.sessionHistory.set(sessionKey, history);

    const headers = {
      'Content-Type': 'application/json',
      'x-qingyu-session-key': sessionKey,
      'x-qingyu-trusted': trusted ? '1' : '0',
    };
    if (!trusted) {
      headers['x-qingyu-allowed-tools'] = String(this.config.nonWhitelistTools ?? '');
    }
    if (this.bridgeApiKey) headers.Authorization = `Bearer ${this.bridgeApiKey}`;

    let replyText = '';
    try {
      const res = await this.fetchImpl(`${this.bridgeBaseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify({ model: 'dsh', stream: false, messages: history }),
      });
      if (!res.ok) {
        this.log(`调用内置桥失败 (${res.status})`);
        return;
      }
      const data = await res.json();
      replyText = String(data?.choices?.[0]?.message?.content ?? '').trim();
    } catch (err) {
      this.log(`调用内置桥异常：${err?.message ?? err}`);
      return;
    }

    if (!replyText) return;
    history.push({ role: 'assistant', content: replyText });
    while (history.length > 20) history.shift();

    const lastMsg = entries[entries.length - 1].msg;
    await this.sendToQingyuRoom({
      roomId,
      rawText: replyText,
      imageBlocks: [],
      clientMsgId: `bot:${lastMsg.id}`,
      replyToId: lastMsg.id,
      bypassDryRun: false,
    });
  }

  // ── 出站双向同步（DSH session/event → 青屿） ──

  onSessionEvent(session, event) {
    const sid = String(session?.id ?? '').trim();
    if (!sid || !event) return;
    const binding = this.#findBindingBySession(sid);
    if (!binding) return;

    this.lastActivityAt.set(sid, Date.now());

    if (event.type === 'turn/start') {
      this.silentTurns.delete(sid);
      this.runningTurns.set(sid, Date.now());
      this.turnOutputs.set(sid, { turn: -1, text: '', imageBlocks: [] });
      return;
    }

    if (event.type === 'user/message') {
      const src = event.data?.source ?? event.data?.message?.source ?? null;
      const kind = String(src?.kind ?? '');
      if (kind === 'qingyu') {
        this.turnHadQingyu.set(sid, true);
      } else if (!kind || kind === 'user') {
        // 本地窗口手打消息：清掉青屿唤醒尾巴，避免后续本地对话误推青屿
        this.wakeTail.delete(sid);
      }
      if (!this.turnOrigin.has(sid) && !PIGGYBACK_SOURCE_KINDS.has(kind)) {
        this.turnOrigin.set(sid, kind || 'user');
      }
      return;
    }

    if (event.type === 'assistant/message') {
      const d = event.data || {};
      if (d.interrupted) {
        this.turnOutputs.set(sid, { turn: -1, text: '', imageBlocks: [] });
        return;
      }
      const text = extractAssistantText(d.message);
      const imgs = extractAssistantImageBlocks(d.message);
      const prev = this.turnOutputs.get(sid) || { turn: -1, text: '', imageBlocks: [] };
      if (text) {
        this.turnOutputs.set(sid, {
          turn: d.turn,
          text,
          imageBlocks: prev.turn === d.turn ? prev.imageBlocks.concat(imgs).slice(0, 10) : imgs,
        });
      } else if (imgs.length > 0) {
        this.turnOutputs.set(sid, {
          turn: d.turn,
          text: prev.turn === d.turn ? prev.text : '',
          imageBlocks: (prev.turn === d.turn ? prev.imageBlocks : []).concat(imgs).slice(0, 10),
        });
      }
      return;
    }

    if (event.type === 'turn/end') {
      const d = event.data || {};
      const completed = d.reason?.kind === 'completed';
      this.runningTurns.delete(sid);
      this.lastActivityAt.delete(sid);

      const wasSilent = this.silentTurns.has(sid);
      if (wasSilent) this.silentTurns.delete(sid);

      const output = this.turnOutputs.get(sid) || { turn: -1, text: '', imageBlocks: [] };
      this.turnOutputs.delete(sid);

      const origin = this.turnOrigin.get(sid) || '';
      const hadOrigin = this.turnOrigin.has(sid);
      const hadQingyu = this.turnHadQingyu.get(sid) === true;
      this.turnOrigin.delete(sid);
      this.turnHadQingyu.delete(sid);

      const turnKey = `${sid}:${d.turn}`;
      const hasContent = Boolean(output.text || output.imageBlocks.length > 0);
      const cfg = this.config;

      if (
        completed &&
        binding.sendEnabled &&
        output.turn === d.turn &&
        hasContent &&
        !this.sentTurns.has(turnKey)
      ) {
        this.sentTurns.add(turnKey);
        if (this.sentTurns.size > 1000) {
          const first = this.sentTurns.values().next().value;
          if (first) this.sentTurns.delete(first);
        }

        const wake = this.wakeState.get(sid) || null;
        this.wakeState.delete(sid);
        const wokeNow = Boolean(wake && Date.now() - wake.at < WAKE_WINDOW_MS);
        if (wokeNow && cfg.wakeTailSeconds > 0) {
          this.wakeTail.set(sid, Date.now() + cfg.wakeTailSeconds * 1000);
        }
        const tailUntil = this.wakeTail.get(sid) || 0;
        const tailActive = tailUntil > Date.now();
        if (tailUntil && !tailActive) this.wakeTail.delete(sid);

        const isQingyuDriven = wokeNow || hadQingyu || tailActive;
        const isLocalUser = !hadQingyu && hadOrigin && (origin === 'user' || origin === '');

        if (wasSilent) {
          this.log(`回复门槛：会话 ${shortId(sid)} 本轮判定不回复，跳过外发`);
        } else if (!cfg.enabled) {
          this.log('总开关已关，跳过外发');
        } else if (!isQingyuDriven && (!cfg.syncAllTurns || (isLocalUser && !cfg.syncAllTurns))) {
          this.log(`会话 ${shortId(sid)} 为桌面本地对话且未开启「同步全部轮次」，跳过外发`);
        } else {
          const rootDir = this.#resolveWorkspaceRoot(session);
          void this.sendToQingyuRoom({
            roomId: binding.roomId,
            rawText: output.text,
            imageBlocks: output.imageBlocks,
            clientMsgId: `dsh:${sid}:${d.turn}`,
            replyToId: wokeNow && wake?.replyToId ? wake.replyToId : null,
            rootDir,
            bypassDryRun: false,
          });
        }
      }

      // 本轮结束后立即补投排队消息
      void this.#flushDeferredForSession(sid);
    }
  }

  #resolveWorkspaceRoot(session) {
    if (this.config.imageRootDir) return this.config.imageRootDir;
    try {
      const cwd = session?.meta?.cwd ?? session?.cwd;
      if (cwd) return String(cwd);
    } catch {
      /* ignore */
    }
    return process.cwd();
  }

  /** 将文本 + 贴纸/表情/图片块上传并发送到指定青屿房间。 */
  async sendToQingyuRoom({
    roomId,
    rawText = '',
    imageBlocks = [],
    clientMsgId,
    replyToId = null,
    rootDir = '',
    bypassDryRun = false,
  }) {
    const cfg = this.config;
    if (!this.apiBase || !cfg.botToken) {
      return { ok: false, error: '未配置青屿服务器地址或 Bot Token' };
    }

    const maxBytes = cfg.maxImageMb * 1024 * 1024;
    const resolved = await resolveOutgoingImages(rawText, {
      rootDir: rootDir || cfg.imageRootDir || process.cwd(),
      sendImages: cfg.sendImages,
      emojiPlaceholderEnabled: cfg.emojiPlaceholderEnabled,
      emojiMap: cfg.emojiMap,
      maxImages: cfg.maxImagesPerMsg,
      maxBytes,
      originalPathLookup: (k) => this.receivedImageMap.get(String(k)) || '',
      fetchImpl: this.fetchImpl,
    });

    // 把 DSH 原生 assistant/message image 块也并入待上传图片
    const allImages = [...resolved.images];
    if (cfg.sendImages && Array.isArray(imageBlocks)) {
      for (const blk of imageBlocks) {
        if (allImages.length >= cfg.maxImagesPerMsg) break;
        const loaded = this.#extractBytesFromImageBlock(blk, maxBytes);
        if (loaded) allImages.push(loaded);
      }
    }

    const finalText = resolved.text;
    if (!finalText && allImages.length === 0) {
      return { ok: false, error: '无正文也无图片可发' };
    }

    if (cfg.dryRun && !bypassDryRun) {
      this.log(
        `[试运行] 将发往 ${roomId}：${finalText.slice(0, 60)}` +
          (allImages.length ? `（附 ${allImages.length} 张图）` : ''),
      );
      return { ok: true, dryRun: true };
    }

    // 上传图片到青屿 /api/media
    const uploadedAttachments = [];
    for (const img of allImages) {
      try {
        const att = await uploadQingyuImage({
          apiBase: this.apiBase,
          botToken: cfg.botToken,
          bytes: img.bytes,
          filename: img.filename,
          mime: img.mime,
          fetchImpl: this.fetchImpl,
        });
        if (att.id) uploadedAttachments.push(att);
      } catch (err) {
        this.log(`上传回发图片 ${img.filename} 失败：${err?.message ?? err}`);
      }
    }

    if (!finalText && uploadedAttachments.length === 0) {
      return { ok: false, error: '图片上传全部失败且无文字内容' };
    }

    const cid = clientMsgId || `bot:${randomUUID()}`;
    try {
      const sendRes = await this.fetchImpl(
        `${this.apiBase}/api/rooms/${encodeURIComponent(roomId)}/messages`,
        {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${cfg.botToken}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            client_msg_id: cid,
            text: finalText,
            reply_to_id: replyToId,
            attachments: uploadedAttachments,
          }),
          signal: AbortSignal.timeout(15_000),
        },
      );
      if (!sendRes.ok) {
        const errText = await sendRes.text().catch(() => '');
        this.log(`发送到 ${roomId} 失败 (HTTP ${sendRes.status})：${errText.slice(0, 100)}`);
        return { ok: false, error: `HTTP ${sendRes.status}` };
      }
      const data = await sendRes.json().catch(() => ({}));
      const msgId = data?.message?.id;
      if (msgId) {
        this.sentBotMsgIds.add(String(msgId));
        if (this.sentBotMsgIds.size > 500) {
          const first = this.sentBotMsgIds.values().next().value;
          if (first) this.sentBotMsgIds.delete(first);
        }
      }
      this.log(
        `DSH → 青屿(${roomId})：已发送「${(finalText || '[图片]').slice(0, 48)}` +
          `${finalText.length > 48 ? '…' : ''}」` +
          (uploadedAttachments.length ? `（+${uploadedAttachments.length}图）` : ''),
      );
      return { ok: true, id: msgId || null };
    } catch (err) {
      this.log(`发送到 ${roomId} 异常：${err?.message ?? err}`);
      return { ok: false, error: err?.message ?? String(err) };
    }
  }

  #extractBytesFromImageBlock(blk, maxBytes) {
    if (!blk || typeof blk !== 'object') return null;
    // 优先查原图缓存（保 GIF 动图）
    const attId = blk.attachment?.attachmentId;
    if (attId && this.receivedImageMap.has(String(attId))) {
      const orig = this.receivedImageMap.get(String(attId));
      try {
        const bytes = readFileSync(orig);
        const det = detectImageMime(bytes);
        if (det && bytes.length <= maxBytes) {
          return { bytes, mime: det.mime, filename: basename(orig) };
        }
      } catch {
        /* ignore */
      }
    }
    if (typeof blk.data === 'string' && blk.data.length > 0) {
      try {
        const bytes = Buffer.from(blk.data, 'base64');
        const det = detectImageMime(bytes);
        if (det && bytes.length <= maxBytes) {
          return { bytes, mime: det.mime, filename: blk.name || `reply.${det.ext}` };
        }
      } catch {
        /* ignore */
      }
    }
    return null;
  }

  // ── 群聊回复门槛工具（qingyu_reply_gate + 下一 tick agent.cancel 真停轮） ──

  #makeReplyGateTool(agent, sessionId) {
    return {
      name: 'qingyu_reply_gate',
      description:
        '青屿群聊回复门槛判定工具。收到开启门槛的群聊消息时，如果判断消息并非在跟你说话、无需回复，调用此工具传入 {"reply": false, "reason": "简短原因"} 立即安静结束本轮；需要回复则无需调用或传 {"reply": true}。',
      inputSchema: {
        type: 'object',
        properties: {
          reply: { type: 'boolean', description: '是否需要回复这条群消息' },
          reason: { type: 'string', description: '简短判断理由' },
        },
        required: ['reply'],
      },
      execute: async (args = {}) => {
        const binding = this.#findBindingBySession(sessionId);
        if (!binding || !binding.gate || binding.type !== 'group') {
          return { ok: true, message: '该会话未开启群回复门槛，直接正常回复即可。' };
        }
        const wake = this.wakeState.get(sessionId);
        if (!wake || Date.now() - wake.at >= WAKE_WINDOW_MS) {
          return { ok: true, message: '本轮不是由青屿群消息唤醒，正常回复即可。' };
        }
        if (wake.mentioned) {
          return { ok: true, message: '对方明确点名或引用了你，直接正常回复。' };
        }

        const val = args?.reply;
        const skip =
          val === false ||
          val === 0 ||
          String(val).toLowerCase() === 'false' ||
          String(val) === '0';

        if (!skip) {
          return { ok: true, message: '已确认需要回复，请正常回答。' };
        }

        this.silentTurns.add(sessionId);
        const reason = String(args?.reason ?? '').trim();
        this.log(
          `回复门槛：判定不回复（${shortId(sessionId)}）${reason ? `，理由：${reason}` : ''}`,
        );

        if (this.config.gateCancelTurn && typeof agent.cancel === 'function') {
          setTimeout(() => {
            try {
              Promise.resolve(agent.cancel({ kind: 'user' })).catch(() => {});
            } catch {
              /* ignore */
            }
          }, 0);
        }

        return { ok: true, message: '好的，本轮不回复青屿，到此为止。' };
      },
    };
  }

  syncReplyGates() {
    const cfg = this.config;
    const neededMap = new Map(); // canonical sessionId -> agent
    for (const b of cfg.bindings || []) {
      if (b.enabled && b.type === 'group' && b.gate && b.sessionId) {
        const agent = this.#findAgent(b.sessionId);
        if (!agent || typeof agent?.ctx?.tools?.register !== 'function') continue;
        const realSid = String(agent?.session?.id || b.sessionId);
        neededMap.set(realSid, agent);
      }
    }

    // 挂载新增或重建后的 agent
    for (const [realSid, agent] of neededMap.entries()) {
      const existing = this.gateHandles.get(realSid);
      if (existing && existing.agent === agent) continue;
      if (existing) {
        try {
          existing.off?.();
        } catch {
          /* ignore */
        }
        this.gateHandles.delete(realSid);
      }
      try {
        const off = agent.ctx.tools.register(this.#makeReplyGateTool(agent, realSid));
        this.gateHandles.set(realSid, { agent, off });
        this.log(`已为群绑定会话 ${shortId(realSid)} 挂载回复门槛工具`);
      } catch (err) {
        this.log(`挂载回复门槛工具失败 (${shortId(realSid)})：${err?.message ?? err}`);
      }
    }

    // 卸载不再需要的门槛工具
    for (const [sid, handle] of [...this.gateHandles.entries()]) {
      if (neededMap.has(sid)) continue;
      try {
        handle.off?.();
      } catch {
        /* ignore */
      }
      this.gateHandles.delete(sid);
      this.log(`已为会话 ${shortId(sid)} 卸载回复门槛工具`);
    }
  }

  // ── 外部控制接口（供设置页与 /dsh-qingyu-bridge/* 路由调用） ──

  async getState() {
    const cfg = this.config;
    const rooms = await this.fetchRoomsList();
    return {
      ok: true,
      version: this.version,
      configFile: this.configStore.configFile,
      config: cfg,
      status: {
        connected: this.connected,
        wsUrl: this.wsUrl,
        apiBase: this.apiBase,
        botUid: this.botUid,
        botNickname: this.botNickname,
        lastError: this.lastError,
      },
      rooms,
      liveSessions: this.listLiveSessions(),
      logs: this.logs.slice(-80),
    };
  }

  async sendTestMessage(roomId) {
    const targetRoom =
      String(roomId || '').trim() ||
      this.config.bindings.find((b) => b.enabled)?.roomId ||
      '';
    if (!targetRoom) {
      return { ok: false, error: '请先指定房间 ID 或添加一条绑定' };
    }
    return this.sendToQingyuRoom({
      roomId: targetRoom,
      rawText: '（这是一条测试消息：DSH ⇄ 青屿双向桥接已连通）',
      clientMsgId: `test:${Date.now()}`,
      bypassDryRun: true,
    });
  }

  async injectExternalMessage(roomId, text) {
    const targetRoom =
      String(roomId || '').trim() ||
      this.config.bindings.find((b) => b.enabled)?.roomId ||
      '';
    const content = String(text ?? '').trim();
    if (!targetRoom || !content) {
      return { ok: false, error: '需要 roomId 和 text' };
    }
    const synthetic = {
      id: `ext_${randomUUID()}`,
      room_id: targetRoom,
      sender_uid: 0,
      sender_nickname: '外部注入',
      text: content,
      attachments: [],
    };
    const binding = this.#findBindingByRoom(targetRoom);
    if (binding && binding.sessionId) {
      const ok = await this.#injectIntoBoundSession(targetRoom, binding, [
        { msg: synthetic, trigger: { accept: true, mentioned: true, fromFollowUp: false } },
      ]);
      return ok ? { ok: true } : { ok: false, error: '目标绑定会话未运行' };
    }
    await this.#dispatchBatch(targetRoom, [
      { msg: synthetic, trigger: { accept: true, mentioned: true, fromFollowUp: false } },
    ]);
    return { ok: true };
  }
}
