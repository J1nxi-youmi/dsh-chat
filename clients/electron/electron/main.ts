import {
  app,
  BrowserWindow,
  dialog,
  ipcMain,
  Menu,
  nativeImage,
  Notification,
  shell,
  Tray,
} from 'electron';
import { spawn } from 'node:child_process';
import * as crypto from 'node:crypto';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

let mainWindow: BrowserWindow | null = null;
let tray: Tray | null = null;
let isQuitting = false;
let minimizeToTray = true;
let currentWindowMode: 'auth' | 'main' = 'auth';

function resolveResourcePath(filename: string): string {
  if (app.isPackaged) {
    return path.join(process.resourcesPath, filename);
  }
  const toolPath = path.resolve(__dirname, '../../../tool', filename);
  if (fs.existsSync(toolPath)) return toolPath;
  const assetPath = path.resolve(__dirname, '../../../assets', filename);
  if (fs.existsSync(assetPath)) return assetPath;
  return toolPath;
}

function sanitizeSegment(raw: string): string {
  const cleaned = raw.replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 120);
  return cleaned || '_default';
}

function getStoreFilePath(namespace: string, key: string): string {
  const baseDir = path.join(app.getPath('userData'), 'qingyu-store', sanitizeSegment(namespace));
  fs.mkdirSync(baseDir, { recursive: true });
  return path.join(baseDir, `${sanitizeSegment(key)}.json`);
}

function readJsonFile(namespace: string, key: string): unknown {
  try {
    const filePath = getStoreFilePath(namespace, key);
    if (!fs.existsSync(filePath)) return null;
    const content = fs.readFileSync(filePath, 'utf-8');
    return JSON.parse(content);
  } catch {
    return null;
  }
}

function writeJsonFile(namespace: string, key: string, value: unknown): boolean {
  try {
    const filePath = getStoreFilePath(namespace, key);
    const tmpPath = `${filePath}.${process.pid}.${Date.now()}.tmp`;
    fs.writeFileSync(tmpPath, JSON.stringify(value), 'utf-8');
    fs.renameSync(tmpPath, filePath);
    return true;
  } catch {
    return false;
  }
}

function deleteJsonFile(namespace: string, key: string): boolean {
  try {
    const filePath = getStoreFilePath(namespace, key);
    if (fs.existsSync(filePath)) {
      fs.unlinkSync(filePath);
    }
    return true;
  } catch {
    return false;
  }
}

function showMainWindow(): void {
  if (!mainWindow) return;
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.show();
  mainWindow.focus();
}

function applyWindowMode(mode: 'auth' | 'main'): void {
  if (!mainWindow) return;
  if (currentWindowMode === mode) return;
  currentWindowMode = mode;

  if (mode === 'auth') {
    if (mainWindow.isMaximized()) mainWindow.unmaximize();
    mainWindow.setMinimumSize(460, 560);
    mainWindow.setSize(540, 620, false);
    mainWindow.setResizable(false);
    mainWindow.center();
  } else {
    mainWindow.setResizable(true);
    mainWindow.setMinimumSize(860, 580);
    mainWindow.setSize(1140, 760, false);
    mainWindow.center();
  }
}

function createTray(): void {
  if (tray) return;
  const icoPath = resolveResourcePath('app_icon.ico');
  const pngPath = resolveResourcePath('app_icon.png');
  const iconFile = fs.existsSync(icoPath) ? icoPath : fs.existsSync(pngPath) ? pngPath : '';
  const trayIcon = iconFile ? nativeImage.createFromPath(iconFile) : nativeImage.createEmpty();

  tray = new Tray(trayIcon);
  tray.setToolTip('青屿');

  const contextMenu = Menu.buildFromTemplate([
    {
      label: '打开青屿',
      click: () => showMainWindow(),
    },
    { type: 'separator' },
    {
      label: '退出青屿',
      click: () => {
        isQuitting = true;
        app.quit();
      },
    },
  ]);

  tray.setContextMenu(contextMenu);
  tray.on('click', () => showMainWindow());
  tray.on('double-click', () => showMainWindow());
}

function createWindow(): void {
  const savedPrefs = readJsonFile('_global', 'app_prefs') as { minimizeToTray?: boolean } | null;
  if (savedPrefs && typeof savedPrefs.minimizeToTray === 'boolean') {
    minimizeToTray = savedPrefs.minimizeToTray;
  }

  const iconPath = resolveResourcePath('app_icon.ico');
  const appIconExists = fs.existsSync(iconPath);

  currentWindowMode = 'auth';
  mainWindow = new BrowserWindow({
    width: 540,
    height: 620,
    minWidth: 460,
    minHeight: 560,
    resizable: false,
    center: true,
    title: '青屿',
    icon: appIconExists ? iconPath : undefined,
    backgroundColor: '#f3f7f7',
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
  });

  Menu.setApplicationMenu(null);

  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:\/\//i.test(url)) {
      void shell.openExternal(url);
    }
    return { action: 'deny' };
  });

  mainWindow.on('close', (event) => {
    if (!isQuitting && minimizeToTray && currentWindowMode === 'main') {
      event.preventDefault();
      mainWindow?.hide();
    }
  });

  const devUrl = process.env.VITE_DEV_SERVER_URL;
  if (devUrl) {
    void mainWindow.loadURL(devUrl);
  } else {
    void mainWindow.loadFile(path.join(__dirname, '../dist/index.html'));
  }

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

const gotSingleInstanceLock = app.requestSingleInstanceLock();
if (!gotSingleInstanceLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    showMainWindow();
  });

  app.on('before-quit', () => {
    isQuitting = true;
  });

  app.whenReady().then(() => {
    if (process.platform === 'win32') {
      app.setAppUserModelId('com.dsh.qingyu');
    }
    createWindow();
    createTray();

    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) {
        createWindow();
      } else {
        showMainWindow();
      }
    });
  });

  app.on('window-all-closed', () => {
    if (process.platform !== 'darwin') {
      app.quit();
    }
  });
}

ipcMain.handle('qingyu:store-get', (_event, namespace: string, key: string) => {
  return readJsonFile(namespace, key);
});

ipcMain.handle('qingyu:store-set', (_event, namespace: string, key: string, value: unknown) => {
  return writeJsonFile(namespace, key, value);
});

ipcMain.handle('qingyu:store-delete', (_event, namespace: string, key: string) => {
  return deleteJsonFile(namespace, key);
});

ipcMain.handle('qingyu:get-env', () => {
  return {
    platform: 'win',
    deviceName: os.hostname() || 'Windows PC',
    appVersion: app.getVersion(),
    isDev: !app.isPackaged,
  };
});

ipcMain.handle('qingyu:set-window-mode', (_event, mode: 'auth' | 'main') => {
  if (mode === 'auth' || mode === 'main') {
    applyWindowMode(mode);
  }
  return true;
});

ipcMain.handle('qingyu:set-minimize-to-tray', (_event, enabled: boolean) => {
  minimizeToTray = Boolean(enabled);
  return true;
});

ipcMain.handle('qingyu:is-focused', () => {
  return Boolean(mainWindow && mainWindow.isVisible() && mainWindow.isFocused() && !mainWindow.isMinimized());
});

ipcMain.handle('qingyu:open-external', (_event, url: string) => {
  if (/^https?:\/\//i.test(url)) {
    return shell.openExternal(url);
  }
  return Promise.resolve();
});

ipcMain.handle(
  'qingyu:save-media-as',
  async (_event, payload: { url: string; filename?: string }) => {
    if (!mainWindow || !payload?.url) return { ok: false, canceled: true };
    const defaultName = (payload.filename || 'qingyu-image.png').replace(/[<>:"/\\|?*]/g, '_');
    const result = await dialog.showSaveDialog(mainWindow, {
      title: '另存为',
      defaultPath: path.join(app.getPath('downloads'), defaultName),
    });
    if (result.canceled || !result.filePath) {
      return { ok: false, canceled: true };
    }
    try {
      const res = await fetch(payload.url);
      if (!res.ok) return { ok: false, error: `下载失败 (${res.status})` };
      const arrayBuf = await res.arrayBuffer();
      fs.writeFileSync(result.filePath, Buffer.from(arrayBuf));
      return { ok: true, filePath: result.filePath };
    } catch (err) {
      return { ok: false, error: err instanceof Error ? err.message : '保存失败' };
    }
  },
);

ipcMain.handle(
  'qingyu:notify',
  (_event, payload: { title: string; body: string; roomId?: string }) => {
    if (!Notification.isSupported()) return false;
    const iconPng = resolveResourcePath('app_icon.png');
    const n = new Notification({
      title: payload.title || '青屿',
      body: payload.body || '',
      icon: fs.existsSync(iconPng) ? iconPng : undefined,
    });
    n.on('click', () => {
      showMainWindow();
      if (mainWindow && payload.roomId) {
        mainWindow.webContents.send('qingyu:notification-click', { roomId: payload.roomId });
      }
    });
    n.show();
    return true;
  },
);

let updateInProgress = false;

function isAllowedUpdateUrl(rawUrl: string): boolean {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.protocol !== 'https:') return false;
    const host = parsed.hostname.toLowerCase();
    return (
      host === 'github.com' ||
      host.endsWith('.githubusercontent.com') ||
      host.endsWith('.github.com')
    );
  } catch {
    return false;
  }
}

function sendUpdateProgress(payload: {
  phase: 'downloading' | 'verifying' | 'installing' | 'error';
  percent: number;
  receivedBytes?: number;
  totalBytes?: number;
  message: string;
}): void {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('qingyu:update-progress', payload);
  }
}

ipcMain.handle(
  'qingyu:download-and-install-update',
  async (
    _event,
    payload: { url: string; filename?: string; expectedSha256?: string },
  ) => {
    if (updateInProgress) {
      return { ok: false, error: '已有更新任务正在进行中' };
    }
    if (!payload?.url || !isAllowedUpdateUrl(payload.url)) {
      return { ok: false, error: '无效的更新包下载地址' };
    }

    updateInProgress = true;
    const safeName = (payload.filename || 'dsh-chat-setup.exe').replace(/[^a-zA-Z0-9._-]/g, '_');
    const updateDir = path.join(app.getPath('temp'), 'qingyu-update');
    fs.mkdirSync(updateDir, { recursive: true });
    const targetPath = path.join(updateDir, safeName);
    const tmpPath = `${targetPath}.${Date.now()}.part`;

    try {
      sendUpdateProgress({
        phase: 'downloading',
        percent: 0,
        receivedBytes: 0,
        totalBytes: 0,
        message: '正在连接下载服务器...',
      });

      const res = await fetch(payload.url, { redirect: 'follow' });
      if (!res.ok || !res.body) {
        throw new Error(`下载失败 (HTTP ${res.status})`);
      }

      const totalBytes = Number(res.headers.get('content-length') || 0);
      const reader = res.body.getReader();
      const writeStream = fs.createWriteStream(tmpPath);
      const hash = crypto.createHash('sha256');
      let receivedBytes = 0;
      let lastReportAt = 0;

      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          if (value && value.byteLength > 0) {
            const buf = Buffer.from(value.buffer, value.byteOffset, value.byteLength);
            hash.update(buf);
            if (!writeStream.write(buf)) {
              await new Promise<void>((resolve) => writeStream.once('drain', resolve));
            }
            receivedBytes += buf.length;

            const now = Date.now();
            if (now - lastReportAt >= 120) {
              lastReportAt = now;
              const percent =
                totalBytes > 0 ? Math.min(99, Math.round((receivedBytes / totalBytes) * 100)) : 0;
              sendUpdateProgress({
                phase: 'downloading',
                percent,
                receivedBytes,
                totalBytes,
                message:
                  totalBytes > 0
                    ? `正在下载安装包... ${percent}%`
                    : `正在下载安装包... ${(receivedBytes / 1024 / 1024).toFixed(1)} MB`,
              });
            }
          }
        }
      } finally {
        await new Promise<void>((resolve, reject) => {
          writeStream.on('error', reject);
          writeStream.end(() => resolve());
        });
      }

      sendUpdateProgress({
        phase: 'verifying',
        percent: 100,
        receivedBytes,
        totalBytes: totalBytes || receivedBytes,
        message: '下载完成，正在校验 SHA256 完整性...',
      });

      const actualSha256 = hash.digest('hex').toLowerCase();
      const expected = (payload.expectedSha256 || '').trim().toLowerCase();
      if (expected && actualSha256 !== expected) {
        try {
          fs.unlinkSync(tmpPath);
        } catch {
          // ignore
        }
        throw new Error('安装包 SHA256 校验失败，已中止安装');
      }

      try {
        if (fs.existsSync(targetPath)) fs.unlinkSync(targetPath);
      } catch {
        // ignore
      }
      fs.renameSync(tmpPath, targetPath);

      sendUpdateProgress({
        phase: 'installing',
        percent: 100,
        receivedBytes,
        totalBytes: totalBytes || receivedBytes,
        message: '校验通过，正在静默覆盖安装并自动重启...',
      });

      const child = spawn(
        targetPath,
        ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'],
        {
          detached: true,
          stdio: 'ignore',
        },
      );
      child.unref();

      // 给渲染进程 300ms 展示提示后退出当前进程，释放文件锁供静默安装完成并拉起新版
      setTimeout(() => {
        isQuitting = true;
        app.quit();
      }, 300);

      return { ok: true };
    } catch (err) {
      try {
        if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
      } catch {
        // ignore
      }
      const message = err instanceof Error ? err.message : '自动更新失败';
      sendUpdateProgress({
        phase: 'error',
        percent: 0,
        message,
      });
      updateInProgress = false;
      return { ok: false, error: message };
    }
  },
);
