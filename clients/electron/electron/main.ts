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
