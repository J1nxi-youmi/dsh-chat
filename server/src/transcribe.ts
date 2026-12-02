import { exec } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import type { DatabaseSync } from 'node:sqlite';

import { HttpError } from './http-utils.js';

const execAsync = promisify(exec);

interface MediaLookupRow {
  id: string;
  name: string;
  mime: string;
  disk_path: string;
}

async function transcribeWithOpenAiApi(
  fullDiskPath: string,
  filename: string,
  mime: string,
  apiUrl: string,
  apiKey: string,
  model: string,
): Promise<string> {
  const bytes = fs.readFileSync(fullDiskPath);
  const form = new FormData();
  const blob = new Blob([bytes], { type: mime || 'audio/webm' });
  form.append('file', blob, filename || 'voice.webm');
  form.append('model', model || 'FunAudioLLM/SenseVoiceSmall');

  const headers: Record<string, string> = {};
  if (apiKey) {
    headers.Authorization = `Bearer ${apiKey}`;
  }

  const res = await fetch(apiUrl, {
    method: 'POST',
    headers,
    body: form,
  });

  if (!res.ok) {
    const detail = await res.text().catch(() => '');
    throw new HttpError(502, `云端语音转写服务异常 (${res.status}) ${detail.slice(0, 120)}`.trim());
  }

  const contentType = res.headers.get('content-type') || '';
  if (contentType.includes('application/json')) {
    const data = (await res.json()) as { text?: string };
    return String(data.text ?? '').trim().slice(0, 2000);
  }
  return (await res.text()).trim().slice(0, 2000);
}

async function transcribeWithCommand(fullDiskPath: string, asrCommand: string): Promise<string> {
  let command = asrCommand.replaceAll('{file}', `"${fullDiskPath}"`);
  command = command.replace(/^node\b/, `"${process.execPath}"`);
  try {
    const { stdout } = await execAsync(command, {
      timeout: 120_000,
      windowsHide: true,
      maxBuffer: 4 * 1024 * 1024,
    });
    return String(stdout ?? '').trim().slice(0, 2000);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    throw new HttpError(502, `语音转写命令执行失败：${msg.slice(0, 120)}`);
  }
}

export async function handleTranscribeMedia(
  db: DatabaseSync,
  uploadsDir: string,
  body: Record<string, unknown>,
): Promise<{ ok: true; id: string; text: string }> {
  let mediaId = String(body.id ?? '').trim();
  if (!mediaId && typeof body.url === 'string') {
    const match = body.url.match(/\/media\/([^/.?]+)/);
    if (match) {
      mediaId = decodeURIComponent(match[1]);
    }
  }
  if (!mediaId) {
    throw new HttpError(400, '缺少语音附件 id');
  }

  const row = db
    .prepare('SELECT id, name, mime, disk_path FROM media WHERE id = ?')
    .get(mediaId) as MediaLookupRow | undefined;
  if (!row) {
    throw new HttpError(404, '找不到该语音附件');
  }

  const fullDiskPath = path.resolve(uploadsDir, row.disk_path);
  const resolvedRoot = path.resolve(uploadsDir);
  if (!fullDiskPath.startsWith(resolvedRoot) || !fs.existsSync(fullDiskPath)) {
    throw new HttpError(404, '语音文件不存在');
  }

  const sttApiUrl = (process.env.STT_API_URL || '').trim();
  const sttApiKey = (process.env.STT_API_KEY || '').trim();
  const sttModel = (process.env.STT_MODEL || 'FunAudioLLM/SenseVoiceSmall').trim();
  const asrCommand = (process.env.ASR_COMMAND || '').trim();

  if (!sttApiUrl && !asrCommand) {
    throw new HttpError(503, '服务端未配置语音转写服务（请在 .env 设置 STT_API_URL 或 ASR_COMMAND）');
  }

  const text = sttApiUrl
    ? await transcribeWithOpenAiApi(fullDiskPath, row.name, row.mime, sttApiUrl, sttApiKey, sttModel)
    : await transcribeWithCommand(fullDiskPath, asrCommand);

  if (!text) {
    throw new HttpError(502, '语音转写未返回有效文字');
  }

  return { ok: true, id: row.id, text };
}
