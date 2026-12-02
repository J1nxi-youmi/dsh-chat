import type { WsConnectionState, WsIncomingEvent } from '../types';

export interface QingyuWsHandlers {
  onStateChange: (state: WsConnectionState) => void;
  onEvent: (event: WsIncomingEvent) => void;
  onAuthError: (message: string) => void;
}

export class QingyuWsClient {
  private readonly wsUrl: string;
  private readonly token: string;
  private readonly handlers: QingyuWsHandlers;

  private ws: WebSocket | null = null;
  private closedManually = false;
  private reconnectAttempt = 0;
  private reconnectTimer: number | null = null;
  private pingTimer: number | null = null;

  constructor(wsUrl: string, token: string, handlers: QingyuWsHandlers) {
    this.wsUrl = wsUrl;
    this.token = token;
    this.handlers = handlers;
  }

  connect(): void {
    this.closedManually = false;
    this.openSocket();
  }

  disconnect(): void {
    this.closedManually = true;
    this.clearTimers();
    if (this.ws) {
      try {
        this.ws.close(1000, 'client disconnect');
      } catch {
        // ignore
      }
      this.ws = null;
    }
    this.handlers.onStateChange('disconnected');
  }

  sendJson(payload: Record<string, unknown>): boolean {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) {
      return false;
    }
    try {
      this.ws.send(JSON.stringify(payload));
      return true;
    } catch {
      return false;
    }
  }

  private openSocket(): void {
    if (this.closedManually) return;
    this.clearTimers();
    this.handlers.onStateChange('connecting');

    let socket: WebSocket;
    try {
      socket = new WebSocket(this.wsUrl);
    } catch {
      this.scheduleReconnect();
      return;
    }

    this.ws = socket;

    socket.onopen = () => {
      if (this.ws !== socket) return;
      // 首帧鉴权（服务端 10s 超时）
      socket.send(JSON.stringify({ type: 'auth', token: this.token }));
    };

    socket.onmessage = (ev) => {
      if (this.ws !== socket) return;
      let data: WsIncomingEvent;
      try {
        data = JSON.parse(String(ev.data)) as WsIncomingEvent;
      } catch {
        return;
      }

      if (data.type === 'auth.ok') {
        this.reconnectAttempt = 0;
        this.handlers.onStateChange('connected');
        this.startHeartbeat();
      } else if (data.type === 'auth.error') {
        this.closedManually = true;
        this.clearTimers();
        this.handlers.onStateChange('disconnected');
        this.handlers.onAuthError(data.error || '鉴权已失效，请重新登录');
        return;
      }

      this.handlers.onEvent(data);
    };

    socket.onerror = () => {
      // onclose 会紧随其后处理重连
    };

    socket.onclose = (ev) => {
      if (this.ws !== socket) return;
      this.ws = null;
      this.clearTimers();
      this.handlers.onStateChange('disconnected');
      if (ev.code === 4001) {
        this.closedManually = true;
        this.handlers.onAuthError('登录凭证已失效，请重新登录');
        return;
      }
      if (!this.closedManually) {
        this.scheduleReconnect();
      }
    };
  }

  private startHeartbeat(): void {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
    }
    this.pingTimer = window.setInterval(() => {
      this.sendJson({ type: 'ping' });
    }, 25_000);
  }

  private scheduleReconnect(): void {
    if (this.closedManually) return;
    const delay = Math.min(1000 * Math.pow(1.6, this.reconnectAttempt), 15_000);
    this.reconnectAttempt += 1;
    this.reconnectTimer = window.setTimeout(() => {
      this.openSocket();
    }, delay);
  }

  private clearTimers(): void {
    if (this.reconnectTimer !== null) {
      window.clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
  }
}
