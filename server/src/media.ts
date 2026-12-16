import fs from 'node:fs';
import path from 'node:path';
import type http from 'node:http';
import type { DatabaseSync } from 'node:sqlite';

import type { AuthContext } from './auth.js';
import { newId, sha256Buffer } from './crypto.js';
import { runWriteTx } from './db.js';
import { detectImageType, extractFileUpload, HttpError, readRawBody } from './http-utils.js';

const MAX_IMAGE_BYTES = 10 * 1024 * 1024; // 10MB
const MAX_GENERAL_BYTES = 100 * 1024 * 1024; // 100MB

const ALLOWED_KINDS = new Set(['image', 'voice', 'file', 'video']);

interface MediaRow {
  id: string;
  sha256: string;
  kind: string;
  name: string;
  mime: string;
  size: number;
  duration: number;
  disk_path: string;
  thumb_path: string;
  uploader_uid: number;
  ref_count: number;
  created_at: number;
}

export async function handleUploadMedia(
  db: DatabaseSync,
  auth: AuthContext,
  req: http.IncomingMessage,
  url: URL,
  uploadsDir: string,
) {
  const kindRaw = (url.searchParams.get('kind') || String(req.headers['x-media-kind'] || 'file'))
    .trim()
    .toLowerCase();
  const kind = ALLOWED_KINDS.has(kindRaw) ? kindRaw : 'file';
  const durationRaw = Number(url.searchParams.get('duration') || req.headers['x-media-duration'] || 0);
  const duration = Number.isFinite(durationRaw) && durationRaw >= 0 ? durationRaw : 0;

  const maxBytes = kind === 'image' ? MAX_IMAGE_BYTES : MAX_GENERAL_BYTES;
  const rawBody = await readRawBody(req, maxBytes + 128 * 1024);

  const fallbackName = decodeSafeFilename(
    url.searchParams.get('name') || String(req.headers['x-filename'] || `${kind}_${Date.now()}`),
  );
  const extracted = extractFileUpload(rawBody, String(req.headers['content-type'] || ''), fallbackName);

  if (extracted.bytes.length === 0) {
    throw new HttpError(400, '上传文件内容为空');
  }
  if (extracted.bytes.length > maxBytes) {
    throw new HttpError(413, `文件大小超过限制（最大 ${Math.round(maxBytes / 1024 / 1024)}MB）`);
  }

  let mime = extracted.contentType;
  let ext = path.extname(extracted.filename).toLowerCase();
  if (kind === 'image') {
    const detected = detectImageType(extracted.bytes);
    if (!detected) {
      throw new HttpError(400, '图片仅支持 jpg、png、webp 格式');
    }
    mime = detected.mime;
    ext = `.${detected.ext}`;
  } else if (!ext || !/^\.[a-z0-9]{1,10}$/.test(ext)) {
    ext = kind === 'voice' ? '.ogg' : '.bin';
  }

  const sha256 = sha256Buffer(extracted.bytes);
  const subDir = path.join(uploadsDir, sha256.slice(0, 2));
  const relDiskPath = path.join(sha256.slice(0, 2), `${sha256}${ext}`);
  const fullDiskPath = path.join(uploadsDir, relDiskPath);

  const mediaId = newId('med');
  const now = Date.now();
  const safeName = extracted.filename.replace(/[\r\n]/g, '').slice(0, 180) || `${kind}${ext}`;

  const created = await runWriteTx(db, () => {
    // sha256 去重：若同哈希文件已在磁盘存在，直接复用 disk_path，不重复落盘
    const existing = db
      .prepare('SELECT disk_path FROM media WHERE sha256 = ? LIMIT 1')
      .get(sha256) as { disk_path: string } | undefined;

    let finalRelPath = relDiskPath;
    if (existing && fs.existsSync(path.join(uploadsDir, existing.disk_path))) {
      finalRelPath = existing.disk_path;
    } else {
      fs.mkdirSync(subDir, { recursive: true });
      if (!fs.existsSync(fullDiskPath)) {
        fs.writeFileSync(fullDiskPath, extracted.bytes);
      }
    }

    db.prepare(`
      INSERT INTO media
        (id, sha256, kind, name, mime, size, duration, disk_path, thumb_path, uploader_uid, ref_count, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, '', ?, 0, ?)
    `).run(
      mediaId,
      sha256,
      kind,
      safeName,
      mime,
      extracted.bytes.length,
      duration,
      finalRelPath,
      auth.uid,
      now,
    );

    return {
      ok: true,
      id: mediaId,
      sha256,
      kind,
      name: safeName,
      mime,
      size: extracted.bytes.length,
      duration,
      url: `/api/media/${mediaId}`,
      created_at: now,
    };
  });

  return created;
}

export function handleServeMedia(
  db: DatabaseSync,
  mediaId: string,
  uploadsDir: string,
  res: http.ServerResponse,
): void {
  const row = db.prepare('SELECT * FROM media WHERE id = ?').get(mediaId) as MediaRow | undefined;
  if (!row) {
    throw new HttpError(404, '附件不存在');
  }

  const fullPath = path.resolve(uploadsDir, row.disk_path);
  const resolvedBase = path.resolve(uploadsDir);
  if (!fullPath.startsWith(resolvedBase) || !fs.existsSync(fullPath)) {
    throw new HttpError(404, '附件文件已缺失');
  }

  const data = fs.readFileSync(fullPath);
  const dispositionType = row.kind === 'image' || row.kind === 'voice' ? 'inline' : 'attachment';
  res.writeHead(200, {
    'Content-Type': row.mime || 'application/octet-stream',
    'Content-Length': data.length,
    'Content-Disposition': `${dispositionType}; filename*=UTF-8''${encodeURIComponent(row.name)}`,
    'Cache-Control': 'private, max-age=86400',
  });
  res.end(data);
}

function decodeSafeFilename(raw: string): string {
  try {
    return path.basename(decodeURIComponent(raw)).trim() || 'file';
  } catch {
    return path.basename(raw).trim() || 'file';
  }
}
