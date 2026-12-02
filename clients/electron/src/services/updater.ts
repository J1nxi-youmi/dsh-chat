import type { ReleaseAssetInfo, UpdateCheckResult } from '../types';

const GITHUB_REPO = 'J1nxi-youmi/dsh-chat';

interface GitHubReleaseAsset {
  name: string;
  size: number;
  browser_download_url: string;
}

interface GitHubReleaseResponse {
  tag_name?: string;
  name?: string;
  body?: string;
  html_url?: string;
  published_at?: string;
  assets?: GitHubReleaseAsset[];
}

function parseVersionParts(raw: string): number[] {
  const cleaned = raw.replace(/^v/i, '').trim();
  const match = cleaned.match(/\d+(\.\d+)*/);
  if (!match) return [0, 0, 0];
  return match[0].split('.').map((n) => Number.parseInt(n, 10) || 0);
}

export function compareVersions(a: string, b: string): number {
  const pa = parseVersionParts(a);
  const pb = parseVersionParts(b);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i += 1) {
    const va = pa[i] ?? 0;
    const vb = pb[i] ?? 0;
    if (va > vb) return 1;
    if (va < vb) return -1;
  }
  return 0;
}

function extractLatestVersion(rel: GitHubReleaseResponse): string {
  const body = rel.body || '';
  const match = body.match(/最新版本[：:]\s*v?([0-9]+(?:\.[0-9]+)*)/i);
  if (match) return match[1];
  const tag = (rel.tag_name || '').replace(/^v/i, '');
  if (/^\d+(\.\d+)+$/.test(tag)) return tag;
  return '0.0.0';
}

function extractReleaseNotes(body: string): string {
  const start = body.indexOf('### 本版更新内容');
  if (start === -1) return body.trim() || '暂无更新说明';
  const rest = body.slice(start + '### 本版更新内容'.length).trim();
  const nextSection = rest.indexOf('\n### ');
  const section = nextSection === -1 ? rest : rest.slice(0, nextSection);
  return section.trim() || '暂无更新说明';
}

function extractAssetSha256(body: string, filename: string): string | undefined {
  const escaped = filename.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const regex = new RegExp(`${escaped}[^\\n]*sha256=([a-f0-9]{64})`, 'i');
  const match = body.match(regex);
  return match ? match[1].toLowerCase() : undefined;
}

function toAssetInfo(body: string, asset?: GitHubReleaseAsset): ReleaseAssetInfo | null {
  if (!asset) return null;
  return {
    name: asset.name,
    size: asset.size,
    downloadUrl: asset.browser_download_url,
    sha256: extractAssetSha256(body, asset.name),
  };
}

/**
 * 检查 App 的 GitHub Release（仅检查 latest-build / App 发布，自动过滤 plugin-* 插件发版）
 */
export async function checkAppUpdate(currentVersion: string): Promise<UpdateCheckResult> {
  const res = await fetch(
    `https://api.github.com/repos/${GITHUB_REPO}/releases/tags/latest-build`,
    {
      headers: { Accept: 'application/vnd.github+json' },
    },
  );
  if (!res.ok) {
    throw new Error(`检查更新失败 (${res.status})`);
  }
  const rel = (await res.json()) as GitHubReleaseResponse;
  const tag = rel.tag_name || '';
  if (tag.startsWith('plugin-')) {
    throw new Error('未找到有效的客户端发布版本');
  }

  const body = rel.body || '';
  const assets = rel.assets ?? [];
  const installerAsset = toAssetInfo(
    body,
    assets.find((a) => a.name.toLowerCase().endsWith('-setup.exe')),
  );
  const portableAsset = toAssetInfo(
    body,
    assets.find(
      (a) => a.name.toLowerCase().includes('windows') && a.name.toLowerCase().endsWith('.zip'),
    ),
  );

  const latestVersion = extractLatestVersion(rel);
  const hasUpdate = compareVersions(latestVersion, currentVersion) > 0;

  return {
    currentVersion,
    latestVersion,
    hasUpdate,
    publishedAt: rel.published_at || '',
    releaseUrl: rel.html_url || `https://github.com/${GITHUB_REPO}/releases/tag/latest-build`,
    notes: extractReleaseNotes(rel.body || ''),
    installerAsset,
    portableAsset,
  };
}
