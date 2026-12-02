import { contextBridge, ipcRenderer } from 'electron';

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
  isFocused: () => Promise<boolean>;
  openExternal: (url: string) => Promise<void>;
  notify: (payload: { title: string; body: string; roomId?: string }) => Promise<boolean>;
  onNotificationClick: (handler: (data: { roomId: string }) => void) => () => void;
}

const api: QingyuDesktopAPI = {
  storeGet: (namespace, key) => ipcRenderer.invoke('qingyu:store-get', namespace, key),
  storeSet: (namespace, key, value) => ipcRenderer.invoke('qingyu:store-set', namespace, key, value),
  storeDelete: (namespace, key) => ipcRenderer.invoke('qingyu:store-delete', namespace, key),
  getEnv: () => ipcRenderer.invoke('qingyu:get-env'),
  isFocused: () => ipcRenderer.invoke('qingyu:is-focused'),
  openExternal: (url) => ipcRenderer.invoke('qingyu:open-external', url),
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
};

contextBridge.exposeInMainWorld('qingyuAPI', api);
