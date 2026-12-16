import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

export const DSH_HOME = join(homedir(), '.dsh');
export const CONFIG_FILE = join(DSH_HOME, 'qingyu-bridge-config.json');
export const INBOX_DIR = join(DSH_HOME, 'qingyu-bridge-inbox');

export const DEFAULT_BRIDGE_CONFIG = Object.freeze({
  enabled: false,
  dryRun: false,
  serverUrl: '',
  botToken: '',
  whitelist: '10001',
  nonWhitelistTools: 'web_search,web_fetch',
  groupReplyMode: 'mention', // 'mention' | 'all'
  bindings: [], // [{ roomId, type: 'dm'|'group', sessionId, enabled, gate, sendEnabled, receiveEnabled, note }]
  syncAllTurns: false,
  wakeTailSeconds: 180,
  batchWindowMs: 1500,
  watchdogSeconds: 180,
  followUpCount: 5,
  followUpSeconds: 120,
  gateCancelTurn: true,
  receiveImages: true,
  sendImages: true,
  maxImagesPerMsg: 4,
  maxImageMb: 10,
  imageRootDir: '',
  emojiPlaceholderEnabled: false,
  emojiMap: {},
  voiceAsrCommand: '',
});

function clampInt(val, min, max, fallback) {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(min, Math.min(max, Math.round(n)));
}

function asBool(val, fallback) {
  if (typeof val === 'boolean') return val;
  if (val === 'true' || val === 1 || val === '1') return true;
  if (val === 'false' || val === 0 || val === '0') return false;
  return fallback;
}

export function normalizeBinding(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const roomId = String(raw.roomId ?? '').trim();
  const sessionId = String(raw.sessionId ?? '').trim();
  if (!roomId) return null;
  const inferredType = roomId.startsWith('group:') ? 'group' : 'dm';
  const type = raw.type === 'group' || raw.type === 'dm' ? raw.type : inferredType;
  return {
    roomId,
    type,
    sessionId,
    enabled: asBool(raw.enabled, true),
    gate: type === 'group' ? asBool(raw.gate, false) : false,
    allowNonWhitelist: asBool(raw.allowNonWhitelist, false),
    sendEnabled: asBool(raw.sendEnabled, true),
    receiveEnabled: asBool(raw.receiveEnabled, true),
    note: String(raw.note ?? '').trim().slice(0, 64),
  };
}

export function normalizeEmojiMap(raw) {
  if (!raw) return {};
  let obj = raw;
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed) return {};
    try {
      obj = JSON.parse(trimmed);
    } catch {
      return {};
    }
  }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return {};
  const out = {};
  for (const [k, v] of Object.entries(obj)) {
    const key = String(k).trim();
    const val = String(v ?? '').trim();
    if (key && val) out[key] = val;
  }
  return out;
}

export function normalizeBridgeConfig(raw = {}, seed = {}) {
  const src = { ...DEFAULT_BRIDGE_CONFIG, ...seed, ...raw };
  const bindings = Array.isArray(src.bindings)
    ? src.bindings.map(normalizeBinding).filter(Boolean)
    : [];

  return {
    enabled: asBool(src.enabled, DEFAULT_BRIDGE_CONFIG.enabled),
    dryRun: asBool(src.dryRun, DEFAULT_BRIDGE_CONFIG.dryRun),
    serverUrl: String(src.serverUrl ?? '').trim(),
    botToken: String(src.botToken ?? '').trim(),
    whitelist: Array.isArray(src.whitelist)
      ? src.whitelist.join(',')
      : String(src.whitelist ?? '10001').trim(),
    nonWhitelistTools: Array.isArray(src.nonWhitelistTools)
      ? src.nonWhitelistTools.join(',')
      : String(src.nonWhitelistTools ?? 'web_search,web_fetch').trim(),
    groupReplyMode: src.groupReplyMode === 'all' ? 'all' : 'mention',
    bindings,
    syncAllTurns: asBool(src.syncAllTurns, false),
    wakeTailSeconds: clampInt(src.wakeTailSeconds, 0, 3600, 180),
    batchWindowMs: clampInt(src.batchWindowMs, 0, 10_000, 1500),
    watchdogSeconds: clampInt(src.watchdogSeconds, 0, 1800, 180),
    followUpCount: clampInt(src.followUpCount, 0, 50, 5),
    followUpSeconds: clampInt(src.followUpSeconds, 0, 600, 120),
    gateCancelTurn: asBool(src.gateCancelTurn, true),
    receiveImages: asBool(src.receiveImages, true),
    sendImages: asBool(src.sendImages, true),
    maxImagesPerMsg: clampInt(src.maxImagesPerMsg, 1, 10, 4),
    maxImageMb: clampInt(src.maxImageMb, 1, 20, 10),
    imageRootDir: String(src.imageRootDir ?? '').trim(),
    emojiPlaceholderEnabled: asBool(src.emojiPlaceholderEnabled, false),
    emojiMap: normalizeEmojiMap(src.emojiMap),
    voiceAsrCommand: String(src.voiceAsrCommand ?? '').trim(),
  };
}

export class BridgeConfigStore {
  /**
   * @param {{ configFile?: string; seed?: Record<string, any> }} [options]
   */
  constructor(options = {}) {
    this.configFile = options.configFile || CONFIG_FILE;
    this.seed = options.seed || {};
    this.cached = null;
  }

  read() {
    if (this.cached) return this.cached;
    let fileObj = {};
    try {
      const text = readFileSync(this.configFile, 'utf8');
      const parsed = JSON.parse(text);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        fileObj = parsed;
      }
    } catch {
      // 首次启动尚无持久化文件，使用 seed + 默认值
    }
    this.cached = normalizeBridgeConfig(fileObj, this.seed);
    return this.cached;
  }

  write(patch = {}) {
    const current = this.read();
    const merged = normalizeBridgeConfig({ ...current, ...patch }, this.seed);
    mkdirSync(dirname(this.configFile), { recursive: true });
    writeFileSync(this.configFile, JSON.stringify(merged, null, 2), 'utf8');
    this.cached = merged;
    return merged;
  }
}
