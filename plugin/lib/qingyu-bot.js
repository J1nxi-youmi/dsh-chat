/**
 * 青屿 IM v2.3 Bot 适配器（零外部依赖，基于 Node 22+ 原生 WebSocket 与 fetch）
 *
 * 严格遵循青屿 v2.3 规范：
 * - 首帧 auth 鉴权 + 25s ping/pong 心跳 + 指数退避断线重连
 * - 白名单用户使用 qingyu:owner:${roomId}，非白名单使用 qingyu:${roomId}:${senderUid}
 * - 确定性幂等 client_msg_id = `bot:${msg.id}`，断线重连绝不重复回复
 * - 语音消息自动尝试调 /api/transcribe 转写后交给 DSH 回答
 */

function normalizeEndpoints(rawServerUrl) {
  const trimmed = String(rawServerUrl ?? '').trim();
  if (!trimmed) return null;
  const withScheme = /^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(trimmed)
    ? trimmed
    : `https://${trimmed}`;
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
}

function parseWhitelist(raw) {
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

export class QingyuBotAdapter {
  /**
   * @param {{
   *   serverUrl: string;
   *   botToken: string;
   *   bridgeBaseUrl: string;
   *   bridgeApiKey?: string;
   *   whitelist?: string | number[];
   *   groupReplyMode?: 'mention' | 'all';
   *   logger?: any;
   * }} options
   */
  constructor(options) {
    const endpoints = normalizeEndpoints(options.serverUrl);
    if (!endpoints) {
      throw new Error('无效的青屿服务器地址');
    }
    this.apiBase = endpoints.apiBase;
    this.wsUrl = endpoints.wsUrl;
    this.botToken = String(options.botToken ?? '').trim();
    this.bridgeBaseUrl = String(options.bridgeBaseUrl ?? '').replace(/\/+$/, '');
    this.bridgeApiKey = String(options.bridgeApiKey ?? '');
    this.whitelist = parseWhitelist(options.whitelist);
    this.groupReplyMode = options.groupReplyMode === 'all' ? 'all' : 'mention';
    this.logger = options.logger;

    this.botUid = 0;
    this.botNickname = 'DSH';
    this.ws = null;
    this.stopped = false;
    this.reconnectAttempt = 0;
    this.reconnectTimer = null;
    this.pingTimer = null;

    /** @type {Map<string, Promise<void>>} */
    this.sessionQueues = new Map();
    /** @type {Map<string, Array<{ role: string; content: string }>>} */
    this.sessionHistory = new Map();
    /** @type {Set<string>} */
    this.handledMsgIds = new Set();
  }

  start() {
    if (!this.botToken) {
      this.logger?.warn?.('[qingyu-bot] 未配置 Bot Token（qingyuBotToken 或 QINGYU_BOT_TOKEN），跳过启动');
      return;
    }
    this.stopped = false;
    this.#connect();
  }

  stop() {
    this.stopped = true;
    this.#clearTimers();
    if (this.ws) {
      try {
        this.ws.close(1000, 'plugin stopped');
      } catch {
        // ignore
      }
      this.ws = null;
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

  #connect() {
    if (this.stopped) return;
    this.#clearTimers();

    if (typeof WebSocket !== 'function') {
      this.logger?.warn?.('[qingyu-bot] 当前 Node 运行时不支持全局 WebSocket（需 Node 22+）');
      return;
    }

    let socket;
    try {
      socket = new WebSocket(this.wsUrl);
    } catch (err) {
      this.logger?.warn?.(`[qingyu-bot] 创建 WebSocket 失败：${err?.message ?? err}`);
      this.#scheduleReconnect();
      return;
    }

    this.ws = socket;

    socket.addEventListener('open', () => {
      if (this.ws !== socket) return;
      socket.send(JSON.stringify({ type: 'auth', token: this.botToken }));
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
        this.botUid = Number(frame.uid || 0);
        this.logger?.info?.(
          `[qingyu-bot] 已连接青屿 v2.3 服务端：${this.wsUrl}（Bot UID=${this.botUid}）`,
        );
        this.#startHeartbeat();
        void this.#fetchMyProfile();
      } else if (frame.type === 'auth.error') {
        this.logger?.warn?.(`[qingyu-bot] 鉴权失败，已停止重连：${frame.error || '未知原因'}`);
        this.stop();
      } else if (frame.type === 'msg.new' && frame.message) {
        this.#enqueueIncomingMessage(frame.room_id || frame.message.room_id, frame.message);
      }
    });

    socket.addEventListener('close', (ev) => {
      if (this.ws !== socket) return;
      this.ws = null;
      this.#clearTimers();
      if (ev.code === 4001) {
        this.logger?.warn?.('[qingyu-bot] Bot Token 已失效（4001），请在青屿客户端重新签发 Token');
        this.stopped = true;
        return;
      }
      if (!this.stopped) {
        this.#scheduleReconnect();
      }
    });

    socket.addEventListener('error', () => {
      // close 事件会接管重连
    });
  }

  #startHeartbeat() {
    if (this.pingTimer) clearInterval(this.pingTimer);
    this.pingTimer = setInterval(() => {
      if (this.ws && this.ws.readyState === WebSocket.OPEN) {
        this.ws.send(JSON.stringify({ type: 'ping' }));
      }
    }, 25_000);
  }

  #scheduleReconnect() {
    if (this.stopped) return;
    const delayMs = Math.min(1000 * Math.pow(1.6, this.reconnectAttempt), 15_000);
    this.reconnectAttempt += 1;
    this.reconnectTimer = setTimeout(() => this.#connect(), delayMs);
  }

  async #fetchMyProfile() {
    try {
      const res = await fetch(`${this.apiBase}/api/me`, {
        headers: { Authorization: `Bearer ${this.botToken}` },
      });
      if (!res.ok) return;
      const data = await res.json();
      if (data?.nickname) {
        this.botNickname = String(data.nickname);
      }
    } catch {
      // ignore
    }
  }

  #shouldReplyInRoom(roomId, msg) {
    if (String(roomId).startsWith('dm:')) return true;
    if (this.groupReplyMode === 'all') return true;
    const text = String(msg.text ?? '');
    if (this.botNickname && text.includes(this.botNickname)) return true;
    if (this.botUid && text.includes(`@${this.botUid}`)) return true;
    return false;
  }

  #enqueueIncomingMessage(roomId, msg) {
    if (!roomId || !msg || !msg.id) return;
    if (msg.revoked || msg.deleted_at) return;
    if (this.botUid && Number(msg.sender_uid) === this.botUid) return;
    if (this.handledMsgIds.has(msg.id)) return;

    if (!this.#shouldReplyInRoom(roomId, msg)) return;

    this.handledMsgIds.add(msg.id);
    if (this.handledMsgIds.size > 1000) {
      const first = this.handledMsgIds.values().next().value;
      if (first) this.handledMsgIds.delete(first);
    }

    const senderUid = Number(msg.sender_uid || 0);
    const trusted = this.whitelist.size === 0 || this.whitelist.has(senderUid);
    const sessionKey = trusted
      ? `qingyu:owner:${roomId}`
      : `qingyu:${roomId}:${senderUid}`;

    const prev = this.sessionQueues.get(sessionKey) ?? Promise.resolve();
    const task = prev
      .catch(() => undefined)
      .then(() => this.#handleMessage(roomId, msg, sessionKey, trusted));
    this.sessionQueues.set(sessionKey, task);
  }

  async #transcribeIfVoice(msg) {
    const voiceAtt = Array.isArray(msg.attachments)
      ? msg.attachments.find((a) => a && a.kind === 'voice' && a.id)
      : null;
    if (!voiceAtt) return '';
    try {
      const res = await fetch(`${this.apiBase}/api/transcribe`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${this.botToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ id: voiceAtt.id }),
      });
      if (!res.ok) return '';
      const data = await res.json();
      return String(data?.text ?? '').trim();
    } catch {
      return '';
    }
  }

  async #handleMessage(roomId, msg, sessionKey, trusted) {
    let userText = String(msg.text ?? '').trim();
    if (!userText) {
      const transcript = await this.#transcribeIfVoice(msg);
      if (transcript) {
        userText = `[语音转文字] ${transcript}`;
      }
    }
    if (!userText) return;

    const history = this.sessionHistory.get(sessionKey) ?? [];
    history.push({ role: 'user', content: userText });
    while (history.length > 20) history.shift();
    this.sessionHistory.set(sessionKey, history);

    const headers = {
      'Content-Type': 'application/json',
      'x-qingyu-session-key': sessionKey,
      'x-qingyu-trusted': trusted ? '1' : '0',
    };
    if (this.bridgeApiKey) {
      headers.Authorization = `Bearer ${this.bridgeApiKey}`;
    }

    let replyText = '';
    try {
      const res = await fetch(`${this.bridgeBaseUrl}/chat/completions`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          model: 'dsh',
          stream: false,
          messages: history,
        }),
      });
      if (!res.ok) {
        this.logger?.warn?.(`[qingyu-bot] 调用 DSH 内置桥失败 (${res.status})`);
        return;
      }
      const data = await res.json();
      replyText = String(data?.choices?.[0]?.message?.content ?? '').trim();
    } catch (err) {
      this.logger?.warn?.(`[qingyu-bot] 调用 DSH 内置桥异常：${err?.message ?? err}`);
      return;
    }

    if (!replyText) return;

    history.push({ role: 'assistant', content: replyText });
    while (history.length > 20) history.shift();

    // 确定性 client_msg_id = bot:<msg.id>，严格幂等防重复回复
    try {
      const sendRes = await fetch(
        `${this.apiBase}/api/rooms/${encodeURIComponent(roomId)}/messages`,
        {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${this.botToken}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            client_msg_id: `bot:${msg.id}`,
            text: replyText,
            reply_to_id: msg.id,
          }),
        },
      );
      if (!sendRes.ok) {
        this.logger?.warn?.(`[qingyu-bot] 回发消息失败 (${sendRes.status})`);
      }
    } catch (err) {
      this.logger?.warn?.(`[qingyu-bot] 回发消息异常：${err?.message ?? err}`);
    }
  }
}
