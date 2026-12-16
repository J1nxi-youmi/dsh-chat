import { exec } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, extname, isAbsolute, join, resolve } from 'node:path';
import { promisify } from 'node:util';

const execAsync = promisify(exec);

export function detectImageMime(bytes) {
  if (!bytes || bytes.length < 4) return null;
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return { mime: 'image/jpeg', ext: 'jpg' };
  }
  if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) {
    return { mime: 'image/png', ext: 'png' };
  }
  if (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x38) {
    return { mime: 'image/gif', ext: 'gif' };
  }
  if (
    bytes.length >= 12 &&
    bytes.subarray(0, 4).toString('ascii') === 'RIFF' &&
    bytes.subarray(8, 12).toString('ascii') === 'WEBP'
  ) {
    return { mime: 'image/webp', ext: 'webp' };
  }
  return null;
}

/**
 * 从青屿服务端下载原图并落盘到 inboxDir，保留 GIF 动图与原图质量。
 */
export async function downloadQingyuImage({
  apiBase,
  botToken,
  mediaId,
  maxBytes,
  inboxDir,
  fetchImpl = fetch,
}) {
  const url = `${apiBase}/api/media/${encodeURIComponent(mediaId)}`;
  const res = await fetchImpl(url, {
    headers: { Authorization: `Bearer ${botToken}` },
    signal: AbortSignal.timeout(20_000),
  });
  if (!res.ok) {
    throw new Error(`HTTP ${res.status}`);
  }
  const arrayBuf = await res.arrayBuffer();
  const bytes = Buffer.from(arrayBuf);
  if (bytes.length === 0) {
    throw new Error('图片为空');
  }
  if (bytes.length > maxBytes) {
    throw new Error(`超过单张上限 ${Math.round(maxBytes / 1024 / 1024)}MB`);
  }
  const detected = detectImageMime(bytes);
  if (!detected) {
    throw new Error('不支持的图片格式');
  }

  let localPath = '';
  if (inboxDir) {
    try {
      mkdirSync(inboxDir, { recursive: true });
      const hash = createHash('sha1').update(bytes).digest('hex').slice(0, 12);
      const safeId = String(mediaId).replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 24) || 'img';
      localPath = join(inboxDir, `${safeId}_${hash}.${detected.ext}`);
      writeFileSync(localPath, bytes);
    } catch {
      localPath = '';
    }
  }

  return {
    bytes,
    base64: bytes.toString('base64'),
    mime: detected.mime,
    ext: detected.ext,
    localPath,
  };
}

/**
 * 将本地图片字节上传到青屿服务端 /api/media，返回附件引用。
 */
export async function uploadQingyuImage({
  apiBase,
  botToken,
  bytes,
  filename,
  mime,
  fetchImpl = fetch,
}) {
  const safeName = String(filename || 'image.png').replace(/[\r\n]/g, '').slice(0, 120);
  const url = `${apiBase}/api/media?kind=image&name=${encodeURIComponent(safeName)}`;
  const res = await fetchImpl(url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${botToken}`,
      'Content-Type': mime || 'application/octet-stream',
      'X-Filename': encodeURIComponent(safeName),
    },
    body: bytes,
    signal: AbortSignal.timeout(30_000),
  });
  if (!res.ok) {
    throw new Error(`上传图片失败 (HTTP ${res.status})`);
  }
  const data = await res.json();
  return {
    id: String(data.id || ''),
    kind: 'image',
    name: String(data.name || safeName),
    mime: String(data.mime || mime || 'image/png'),
    size: Number(data.size || bytes.length),
  };
}

/**
 * 从来源（本地路径或 http(s) URL）读取图片字节。
 */
export async function loadImageSource(src, { rootDir = '', maxBytes = 10 * 1024 * 1024, fetchImpl = fetch } = {}) {
  const raw = String(src ?? '').trim();
  if (!raw) return null;

  if (/^https?:\/\//i.test(raw)) {
    const res = await fetchImpl(raw, { signal: AbortSignal.timeout(15_000) });
    if (!res.ok) return null;
    const bytes = Buffer.from(await res.arrayBuffer());
    if (bytes.length === 0 || bytes.length > maxBytes) return null;
    const detected = detectImageMime(bytes);
    if (!detected) return null;
    const urlName = basename(new URL(raw).pathname) || `image.${detected.ext}`;
    return { bytes, mime: detected.mime, filename: urlName };
  }

  let filePath = raw;
  if (filePath.startsWith('file://')) {
    try {
      filePath = decodeURIComponent(new URL(filePath).pathname);
      if (/^\/[a-zA-Z]:\//.test(filePath)) filePath = filePath.slice(1);
    } catch {
      return null;
    }
  }
  if (!isAbsolute(filePath)) {
    const baseDir = rootDir || process.cwd();
    filePath = resolve(baseDir, filePath);
  }
  if (!existsSync(filePath)) return null;
  const bytes = readFileSync(filePath);
  if (bytes.length === 0 || bytes.length > maxBytes) return null;
  const detected = detectImageMime(bytes);
  if (!detected) return null;
  return {
    bytes,
    mime: detected.mime,
    filename: basename(filePath) || `image.${detected.ext}`,
  };
}

/**
 * 解析 AI 输出正文里的：
 * 1) Markdown 图片 `![alt](path_or_url)` —— 解析并剥离原始 markdown 串
 * 2) `[表情: 名称]` 占位符 —— 命中 emojiMap 时转为图片并剥离占位符；未命中保留原文
 */
export async function resolveOutgoingImages(
  rawText,
  {
    rootDir = '',
    sendImages = true,
    emojiPlaceholderEnabled = false,
    emojiMap = {},
    maxImages = 4,
    maxBytes = 10 * 1024 * 1024,
    originalPathLookup = null,
    fetchImpl = fetch,
  } = {},
) {
  let text = String(rawText ?? '');
  /** @type {Array<{ bytes: Buffer; mime: string; filename: string }>} */
  const images = [];

  if (!sendImages) {
    return { text: text.trim(), images };
  }

  // 1) Markdown 图片 ![alt](target)
  const mdRegex = /!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g;
  const mdMatches = [...text.matchAll(mdRegex)];
  for (const m of mdMatches) {
    if (images.length >= maxImages) break;
    const full = m[0];
    let target = m[2].trim().replace(/^<|>$/g, '');
    if (typeof originalPathLookup === 'function') {
      const orig = originalPathLookup(target);
      if (orig) target = orig;
    }
    try {
      const loaded = await loadImageSource(target, { rootDir, maxBytes, fetchImpl });
      if (loaded) {
        images.push(loaded);
        text = text.replace(full, '').trim();
      }
    } catch {
      // 读不到就保留原文
    }
  }

  // 2) [表情: 名称] 映射
  if (emojiPlaceholderEnabled && emojiMap && typeof emojiMap === 'object') {
    const emojiRegex = /\[表情[:：]\s*([^\]\r\n]+?)\s*\]/g;
    const emojiMatches = [...text.matchAll(emojiRegex)];
    for (const m of emojiMatches) {
      if (images.length >= maxImages) break;
      const full = m[0];
      const name = m[1].trim();
      const mapped = emojiMap[name];
      if (!mapped) continue;
      try {
        const loaded = await loadImageSource(mapped, { rootDir, maxBytes, fetchImpl });
        if (loaded) {
          images.push(loaded);
          text = text.replace(full, '').trim();
        }
      } catch {
        // 找不到映射文件就原样保留
      }
    }
  }

  return { text: text.replace(/\n{3,}/g, '\n\n').trim(), images };
}

/**
 * 语音转文字双通道：优先青屿服务端 /api/transcribe；失败时兜底跑本机自定义转写命令（{file}）。
 */
export async function transcribeVoiceDualChannel({
  apiBase,
  botToken,
  mediaId,
  voiceAsrCommand = '',
  fetchImpl = fetch,
}) {
  // 1) 优先调青屿服务端 /api/transcribe
  try {
    const res = await fetchImpl(`${apiBase}/api/transcribe`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${botToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ id: mediaId }),
      signal: AbortSignal.timeout(25_000),
    });
    if (res.ok) {
      const data = await res.json();
      const text = String(data?.text ?? '').trim();
      if (text) return text;
    }
  } catch {
    // 走本机命令兜底
  }

  const cmdTemplate = String(voiceAsrCommand ?? '').trim();
  if (!cmdTemplate || !cmdTemplate.includes('{file}')) return '';

  // 2) 下载语音到本地临时文件后跑本机转写命令
  let tmpPath = '';
  try {
    const mediaRes = await fetchImpl(`${apiBase}/api/media/${encodeURIComponent(mediaId)}`, {
      headers: { Authorization: `Bearer ${botToken}` },
      signal: AbortSignal.timeout(20_000),
    });
    if (!mediaRes.ok) return '';
    const bytes = Buffer.from(await mediaRes.arrayBuffer());
    if (bytes.length === 0) return '';
    const ct = String(mediaRes.headers.get('content-type') || '');
    const ext = ct.includes('mp4') || ct.includes('m4a')
      ? '.m4a'
      : ct.includes('wav')
        ? '.wav'
        : ct.includes('mpeg')
          ? '.mp3'
          : extname(String(mediaId)) || '.ogg';
    tmpPath = join(tmpdir(), `qingyu_voice_${Date.now()}_${Math.random().toString(36).slice(2, 7)}${ext}`);
    writeFileSync(tmpPath, bytes);

    const cmd = cmdTemplate.replaceAll('{file}', tmpPath);
    const { stdout } = await execAsync(cmd, { timeout: 60_000, maxBuffer: 1024 * 1024 });
    const lines = String(stdout ?? '')
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter(Boolean);
    return lines.length > 0 ? lines[lines.length - 1] : '';
  } catch {
    return '';
  } finally {
    if (tmpPath) {
      try {
        unlinkSync(tmpPath);
      } catch {
        /* ignore */
      }
    }
  }
}
