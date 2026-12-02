import React, { useCallback, useEffect, useState } from 'react';
import { AuthScreen } from './components/AuthScreen';
import { ChatLayout } from './components/ChatLayout';
import { ServerScreen } from './components/ServerScreen';
import { performHandshake } from './services/api';
import {
  clearHostSession,
  clearLastServer,
  getAppPreferences,
  getHostSession,
  getLastServer,
  getServerHistory,
  saveAppPreferences,
  saveHostSession,
  saveLastServer,
} from './services/storage';
import type { AppPreferences, ServerProfile, SessionData, UserProfile } from './types';

type AppStage = 'boot' | 'server' | 'auth' | 'chat';

export const App: React.FC = () => {
  const [stage, setStage] = useState<AppStage>('boot');
  const [server, setServer] = useState<ServerProfile | null>(null);
  const [session, setSession] = useState<SessionData | null>(null);
  const [history, setHistory] = useState<ServerProfile[]>([]);
  const [deviceName, setDeviceName] = useState('Windows PC');
  const [appVersion, setAppVersion] = useState('2.3.0');
  const [isDev, setIsDev] = useState(false);
  const [prefs, setPrefs] = useState<AppPreferences>({ theme: 'system', minimizeToTray: true });
  const [toast, setToast] = useState<string | null>(null);

  const showToast = useCallback((text: string) => {
    setToast(text);
    window.setTimeout(() => {
      setToast((curr) => (curr === text ? null : curr));
    }, 3200);
  }, []);

  // 应用主题与托盘偏好
  useEffect(() => {
    document.documentElement.setAttribute('data-theme', prefs.theme);
    void window.qingyuAPI?.setMinimizeToTray(prefs.minimizeToTray);
  }, [prefs]);

  // 根据当前阶段动态切换独立登录小窗（540×620）与三栏聊天主窗口（1140×760）
  useEffect(() => {
    if (stage === 'boot') return;
    const mode = stage === 'chat' ? 'main' : 'auth';
    void window.qingyuAPI?.setWindowMode(mode);
  }, [stage]);

  const handlePrefsChange = useCallback((next: AppPreferences) => {
    setPrefs(next);
    void saveAppPreferences(next);
  }, []);

  useEffect(() => {
    let cancelled = false;
    const init = async () => {
      let devFlag = false;
      if (window.qingyuAPI) {
        try {
          const env = await window.qingyuAPI.getEnv();
          devFlag = Boolean(env.isDev);
          if (!cancelled) {
            setDeviceName(env.deviceName || 'Windows PC');
            setAppVersion(env.appVersion || '2.3.0');
            setIsDev(devFlag);
          }
        } catch {
          // ignore
        }
      }

      const [savedPrefs, lastServer, serverHistory] = await Promise.all([
        getAppPreferences(),
        getLastServer(),
        getServerHistory(),
      ]);
      if (cancelled) return;
      setPrefs(savedPrefs);
      setHistory(serverHistory);

      if (!lastServer) {
        setStage('server');
        return;
      }

      setServer(lastServer);
      const savedSession = await getHostSession(lastServer.host);
      if (cancelled) return;

      if (savedSession) {
        setSession(savedSession);
        setStage('chat');
      } else {
        setStage('auth');
      }

      void performHandshake(lastServer.apiBase, devFlag)
        .then((fresh) => {
          if (!cancelled) {
            setServer(fresh);
            void saveLastServer(fresh);
          }
        })
        .catch(() => undefined);
    };

    void init();
    return () => {
      cancelled = true;
    };
  }, []);

  const handleServerConnected = async (profile: ServerProfile) => {
    await saveLastServer(profile);
    const updatedHistory = await getServerHistory();
    setHistory(updatedHistory);
    setServer(profile);

    const existingSession = await getHostSession(profile.host);
    if (existingSession) {
      setSession(existingSession);
      setStage('chat');
    } else {
      setSession(null);
      setStage('auth');
    }
  };

  const handleAuthenticated = async (newSession: SessionData) => {
    if (!server) return;
    await saveHostSession(server.host, newSession);
    setSession(newSession);
    setStage('chat');
  };

  const handleUserUpdated = useCallback(
    (updatedUser: UserProfile) => {
      setSession((prev) => {
        if (!prev || !server) return prev;
        const next: SessionData = { ...prev, user: updatedUser };
        void saveHostSession(server.host, next);
        return next;
      });
    },
    [server],
  );

  const handleLogout = useCallback(
    (reason?: string) => {
      if (server) {
        void clearHostSession(server.host);
      }
      setSession(null);
      setStage(server ? 'auth' : 'server');
      if (reason) {
        showToast(reason);
      }
    },
    [server, showToast],
  );

  const handleSwitchServer = useCallback(() => {
    void clearLastServer();
    setSession(null);
    setStage('server');
  }, []);

  if (stage === 'boot') {
    return (
      <div className="center-screen">
        <div className="auth-card" style={{ alignItems: 'center' }}>
          <div className="field-hint">正在启动青屿...</div>
        </div>
      </div>
    );
  }

  return (
    <>
      {stage === 'server' && (
        <ServerScreen
          initialHost={server?.host ?? ''}
          history={history}
          allowInsecureLocal={isDev}
          onConnected={(profile) => void handleServerConnected(profile)}
        />
      )}

      {stage === 'auth' && server && (
        <AuthScreen
          server={server}
          deviceName={deviceName}
          onAuthenticated={(s) => void handleAuthenticated(s)}
          onSwitchServer={handleSwitchServer}
        />
      )}

      {stage === 'chat' && server && session && (
        <ChatLayout
          server={server}
          session={session}
          appVersion={appVersion}
          prefs={prefs}
          onPrefsChange={handlePrefsChange}
          onUserUpdated={handleUserUpdated}
          onLogout={handleLogout}
          onSwitchServer={handleSwitchServer}
          onNotify={showToast}
        />
      )}

      {toast && <div className="toast">{toast}</div>}
    </>
  );
};
