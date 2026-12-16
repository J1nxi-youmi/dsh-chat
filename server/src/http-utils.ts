import type http from 'node:http';

export class HttpError extends Error {
  readonly statusCode: number;

  constructor(statusCode: number, message: string) {
    super(message);
    this.statusCode = statusCode;
  }
}

export function sendJson(res: http.ServerResponse, statusCode: number, payload: unknown): void {
  const body = JSON.stringify(payload);
  const headers: Record<string, string | number> = {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  };
  if (statusCode === 413) {
    headers['Connection'] = 'close';
  }
  res.writeHead(statusCode, headers);
  res.end(body);
}

export async function readRawBody(req: http.IncomingMessage, maxBytes: number): Promise<Buffer> {
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of req) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    total += buf.length;
    if (total > maxBytes) {
      throw new HttpError(
        413,
        `请求体超过最大限制（${Math.max(1, Math.round(maxBytes / 1024 / 1024))}MB）`,
      );
    }
    chunks.push(buf);
  }
  return Buffer.concat(chunks);
}

export async function readJsonBody<T extends Record<string, unknown> = Record<string, unknown>>(
  req: http.IncomingMessage,
  maxBytes = 1024 * 1024,
): Promise<T> {
  const buf = await readRawBody(req, maxBytes);
  if (buf.length === 0) return {} as T;
  let parsed: unknown;
  try {
    parsed = JSON.parse(buf.toString('utf8'));
  } catch {
    throw new HttpError(400, '请求体 JSON 格式错误');
  }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new HttpError(400, '请求体必须为 JSON 对象');
  }
  return parsed as T;
}

export function getClientIp(req: http.IncomingMessage): string {
  const forwarded = req.headers['x-forwarded-for'];
  if (typeof forwarded === 'string' && forwarded.trim()) {
    return forwarded.split(',')[0].trim();
  }
  return req.socket.remoteAddress || 'unknown';
}

export interface ExtractedUpload {
  bytes: Buffer;
  filename: string;
  contentType: string;
}

/**
 * 兼容 raw 二进制上传与 multipart/form-data 文件字段上传。
 */
export function extractFileUpload(
  rawBody: Buffer,
  contentTypeHeader: string,
  fallbackFilename: string,
): ExtractedUpload {
  const ct = contentTypeHeader.toLowerCase();
  if (!ct.includes('multipart/form-data')) {
    return {
      bytes: rawBody,
      filename: fallbackFilename,
      contentType: contentTypeHeader.split(';')[0].trim() || 'application/octet-stream',
    };
  }

  const boundaryMatch = contentTypeHeader.match(/boundary=([^;\s]+)/i);
  if (!boundaryMatch) {
    throw new HttpError(400, '无效的 multipart/form-data 边界');
  }
  const boundary = boundaryMatch[1].replace(/^"|"$/g, '');
  const marker = Buffer.from(`--${boundary}`);
  const headerSep = Buffer.from('\r\n\r\n');

  let pos = rawBody.indexOf(marker);
  while (pos !== -1) {
    const partStart = pos + marker.length;
    if (rawBody.subarray(partStart, partStart + 2).equals(Buffer.from('--'))) {
      break;
    }
    const nextPos = rawBody.indexOf(marker, partStart);
    if (nextPos === -1) break;

    const headerEnd = rawBody.indexOf(headerSep, partStart);
    if (headerEnd !== -1 && headerEnd < nextPos) {
      const headersText = rawBody.subarray(partStart, headerEnd).toString('utf8');
      const fnMatch = headersText.match(/filename="([^"]*)"/i);
      if (fnMatch) {
        const partCtMatch = headersText.match(/content-type:\s*([^\r\n]+)/i);
        const dataStart = headerEnd + headerSep.length;
        let dataEnd = nextPos;
        if (dataEnd >= 2 && rawBody[dataEnd - 2] === 0x0d && rawBody[dataEnd - 1] === 0x0a) {
          dataEnd -= 2;
        }
        return {
          bytes: rawBody.subarray(dataStart, dataEnd),
          filename: fnMatch[1] || fallbackFilename,
          contentType: (partCtMatch?.[1] || 'application/octet-stream').trim(),
        };
      }
    }
    pos = nextPos;
  }

  throw new HttpError(400, '未在表单中找到上传文件字段');
}

export function detectImageType(buf: Buffer): { ext: string; mime: string } | null {
  if (
    buf.length >= 8 &&
    buf[0] === 0x89 &&
    buf[1] === 0x50 &&
    buf[2] === 0x4e &&
    buf[3] === 0x47
  ) {
    return { ext: 'png', mime: 'image/png' };
  }
  if (buf.length >= 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) {
    return { ext: 'jpg', mime: 'image/jpeg' };
  }
  if (
    buf.length >= 12 &&
    buf[0] === 0x52 &&
    buf[1] === 0x49 &&
    buf[2] === 0x46 &&
    buf[3] === 0x46 &&
    buf[8] === 0x57 &&
    buf[9] === 0x45 &&
    buf[10] === 0x42 &&
    buf[11] === 0x50
  ) {
    return { ext: 'webp', mime: 'image/webp' };
  }
  return null;
}
