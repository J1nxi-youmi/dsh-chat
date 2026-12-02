import React, { useCallback, useEffect, useState } from 'react';
import { AuthScreen } from './components/AuthScreen';
import { ChatLayout } from './components/ChatLayout';
import { ServerScreen } from './components/ServerScreen';
import { performHandshake } from './services/api';
import {
  clearHostSession,
  clearLastServer,
  getHostSession,
  getLastServer,
  getServerHistory,
  saveHostSession,
  saveLastServer,
} from './services/storage';
import type { ServerProfile, SessionData, UserProfile } from './types';

type AppStage = 'boot' | 'server' | 'auth' | 'chat';

export const App: React.FC = () => {
  const [stage, setStage] = useState<AppStage>('boot');
  const [server, setServer] = useState<ServerProfile | null>(null);
  const [session, setSession] = useState<SessionData | null>(null);
  const [history, setHistory] = useState<ServerProfile[]>([]);
  const [deviceName, setDeviceName] = useState('Windows PC');
  const [isDev, setIsDev] = useState(false);
  const [toast, setToast] = useState<string | null>(null);

  const showToast = useCallback((text: string) => {
    setToast(text);
    window.setTimeout(() => {
      setToast((curr) => (curr === text ? null : curr));
    }, 3200);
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
            setIsDev(devFlag);
          }
        } catch {
          // ignore
        }
      }

      const [lastServer, serverHistory] = await Promise.all([
        getLastServer(),
        getServerHistory(),
      ]);
      if (cancelled) return;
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

      // 后台静默刷新一次握手配置（例如 register 开关变更）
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
        <div className="field-hint">正在启动青屿...</div>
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
