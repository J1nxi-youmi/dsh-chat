import type http from 'node:http';

import { getClientIp, HttpError, sendJson } from './http-utils.js';

export const PROTO_VERSION = 1;
export const MIN_CLIENT_PROTO = 1;

const RATE_LIMIT_WINDOW_MS = 60_000;
const RATE_LIMIT_MAX_PER_IP = 30;

interface RateBucket {
  count: number;
  resetAt: number;
}

export interface HandshakeConfig {
  serverName: string;
  port: number;
  publicUrl: string;
  allowedOrigins: string[];
  registerMode: 'invite' | 'open' | 'closed';
}

export class HandshakeHandler {
  private readonly config: HandshakeConfig;
  private readonly buckets = new Map<string, RateBucket>();

  constructor(config: HandshakeConfig) {
    this.config = config;
  }

  private checkRateLimit(ip: string): void {
    const now = Date.now();
    // 轻量清理过期桶，防止内存增长
    if (this.buckets.size > 1000) {
      for (const [key, b] of this.buckets) {
        if (b.resetAt <= now) this.buckets.delete(key);
      }
    }

    const existing = this.buckets.get(ip);
    if (!existing || existing.resetAt <= now) {
      this.buckets.set(ip, { count: 1, resetAt: now + RATE_LIMIT_WINDOW_MS });
      return;
    }

    if (existing.count >= RATE_LIMIT_MAX_PER_IP) {
      throw new HttpError(429, '握手请求过于频繁，请 1 分钟后再试');
    }
    existing.count += 1;
  }

  private resolveAndVerifyOrigin(req: http.IncomingMessage): URL {
    const protoHeader = (req.headers['x-forwarded-proto'] || '')
      .toString()
      .split(',')[0]
      .trim()
      .toLowerCase();
    const hostHeader = (req.headers['x-forwarded-host'] || req.headers.host || '')
      .toString()
      .split(',')[0]
      .trim();

    const configuredRaw = this.config.publicUrl.trim().replace(/\/+$/, '');
    let targetUrl: URL;

    if (configuredRaw) {
      try {
        targetUrl = new URL(configuredRaw);
      } catch {
        throw new HttpError(500, '服务端 PUBLIC_URL 配置无效');
      }

      // 同源校验：若请求携带 Host 且不在允许列表内，仅当与 PUBLIC_URL 同主机（或本地调试回环）时放行
      if (hostHeader) {
        const reqHostLower = hostHeader.toLowerCase();
        const pubHostLower = targetUrl.host.toLowerCase();
        const isLoopback =
          reqHostLower.startsWith('127.0.0.1') || reqHostLower.startsWith('localhost');
        const inAllowList = this.config.allowedOrigins.some((origin) => {
          try {
            return new URL(origin).host.toLowerCase() === reqHostLower;
          } catch {
            return false;
          }
        });

        if (reqHostLower !== pubHostLower && !isLoopback && !inAllowList) {
          throw new HttpError(400, 'Host 与服务端 PUBLIC_URL 不同源，拒绝握手');
        }
      }
    } else {
      const scheme = protoHeader === 'https' ? 'https' : 'http';
      const fallbackHost = hostHeader || `127.0.0.1:${this.config.port}`;
      targetUrl = new URL(`${scheme}://${fallbackHost}`);
    }

    return targetUrl;
  }

  handle(req: http.IncomingMessage, res: http.ServerResponse): void {
    const ip = getClientIp(req);
    this.checkRateLimit(ip);

    const originUrl = this.resolveAndVerifyOrigin(req);
    const apiOrigin = originUrl.origin;
    const wsScheme = originUrl.protocol === 'https:' ? 'wss:' : 'ws:';
    const wsUrl = `${wsScheme}//${originUrl.host}/ws`;

    sendJson(res, 200, {
      ok: true,
      server_name: this.config.serverName,
      proto: PROTO_VERSION,
      min_client: MIN_CLIENT_PROTO,
      api: apiOrigin,
      ws: wsUrl,
      register: this.config.registerMode,
    });
  }
}
