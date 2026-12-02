import { app, BrowserWindow, ipcMain, Notification, shell, Menu } from 'electron';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';

let mainWindow: BrowserWindow | null = null;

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

function createWindow(): void {
  const iconPath = resolveResourcePath('app_icon.ico');
  const appIconExists = fs.existsSync(iconPath);

  mainWindow = new BrowserWindow({
    width: 1120,
    height: 760,
    minWidth: 820,
    minHeight: 560,
    title: '青屿',
    icon: appIconExists ? iconPath : undefined,
    backgroundColor: '#f4f7f7',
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
    if (mainWindow) {
      if (mainWindow.isMinimized()) mainWindow.restore();
      mainWindow.focus();
    }
  });

  app.whenReady().then(() => {
    if (process.platform === 'win32') {
      app.setAppUserModelId('com.dsh.qingyu');
    }
    createWindow();

    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) {
        createWindow();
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

ipcMain.handle('qingyu:is-focused', () => {
  return Boolean(mainWindow && mainWindow.isFocused() && !mainWindow.isMinimized());
});

ipcMain.handle('qingyu:open-external', (_event, url: string) => {
  if (/^https?:\/\//i.test(url)) {
    return shell.openExternal(url);
  }
  return Promise.resolve();
});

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
      if (mainWindow) {
        if (mainWindow.isMinimized()) mainWindow.restore();
        mainWindow.show();
        mainWindow.focus();
        if (payload.roomId) {
          mainWindow.webContents.send('qingyu:notification-click', { roomId: payload.roomId });
        }
      }
    });
    n.show();
    return true;
  },
);
