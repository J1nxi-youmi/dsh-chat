import { contextBridge, ipcRenderer } from 'electron';

export interface UpdateProgressEvent {
  phase: 'downloading' | 'verifying' | 'installing' | 'error';
  percent: number;
  receivedBytes?: number;
  totalBytes?: number;
  message: string;
}

export interface QingyuDesktopAPI {
  storeGet: <T = unknown>(namespace: string, key: string) => Promise<T | null>;
  storeSet: (namespace: string, key: string, value: unknown) => Promise<boolean>;
  storeDelete: (namespace: string, key: string) => Promise<boolean>;
  getEnv: () => Promise<{
    platform: string;
    deviceName: string;
    appVersion: string;
    isDev: boolean;
  }>;
  setWindowMode: (mode: 'auth' | 'main') => Promise<boolean>;
  setMinimizeToTray: (enabled: boolean) => Promise<boolean>;
  isFocused: () => Promise<boolean>;
  openExternal: (url: string) => Promise<void>;
  saveMediaAs: (payload: {
    url: string;
    filename?: string;
  }) => Promise<{ ok: boolean; canceled?: boolean; filePath?: string; error?: string }>;
  notify: (payload: { title: string; body: string; roomId?: string }) => Promise<boolean>;
  onNotificationClick: (handler: (data: { roomId: string }) => void) => () => void;
  downloadAndInstallUpdate: (payload: {
    url: string;
    filename?: string;
    expectedSha256?: string;
  }) => Promise<{ ok: boolean; error?: string }>;
  onUpdateProgress: (handler: (data: UpdateProgressEvent) => void) => () => void;
}

const api: QingyuDesktopAPI = {
  storeGet: (namespace, key) => ipcRenderer.invoke('qingyu:store-get', namespace, key),
  storeSet: (namespace, key, value) => ipcRenderer.invoke('qingyu:store-set', namespace, key, value),
  storeDelete: (namespace, key) => ipcRenderer.invoke('qingyu:store-delete', namespace, key),
  getEnv: () => ipcRenderer.invoke('qingyu:get-env'),
  setWindowMode: (mode) => ipcRenderer.invoke('qingyu:set-window-mode', mode),
  setMinimizeToTray: (enabled) => ipcRenderer.invoke('qingyu:set-minimize-to-tray', enabled),
  isFocused: () => ipcRenderer.invoke('qingyu:is-focused'),
  openExternal: (url) => ipcRenderer.invoke('qingyu:open-external', url),
  saveMediaAs: (payload) => ipcRenderer.invoke('qingyu:save-media-as', payload),
  notify: (payload) => ipcRenderer.invoke('qingyu:notify', payload),
  onNotificationClick: (handler) => {
    const listener = (_event: Electron.IpcRendererEvent, data: { roomId: string }) => {
      if (data && typeof data.roomId === 'string') {
        handler(data);
      }
    };
    ipcRenderer.on('qingyu:notification-click', listener);
    return () => {
      ipcRenderer.removeListener('qingyu:notification-click', listener);
    };
  },
  downloadAndInstallUpdate: (payload) =>
    ipcRenderer.invoke('qingyu:download-and-install-update', payload),
  onUpdateProgress: (handler) => {
    const listener = (_event: Electron.IpcRendererEvent, data: UpdateProgressEvent) => {
      if (data && typeof data.phase === 'string') {
        handler(data);
      }
    };
    ipcRenderer.on('qingyu:update-progress', listener);
    return () => {
      ipcRenderer.removeListener('qingyu:update-progress', listener);
    };
  },
};

contextBridge.exposeInMainWorld('qingyuAPI', api);
