import React, { useState } from 'react';
import { AlertCircle, ArrowRight, Globe, Loader2 } from 'lucide-react';
import { HandshakeError, performHandshake } from '../services/api';
import type { ServerProfile } from '../types';

interface ServerScreenProps {
  initialHost?: string;
  history: ServerProfile[];
  allowInsecureLocal: boolean;
  onConnected: (profile: ServerProfile) => void;
}

export const ServerScreen: React.FC<ServerScreenProps> = ({
  initialHost = '',
  history,
  allowInsecureLocal,
  onConnected,
}) => {
  const [hostInput, setHostInput] = useState(initialHost);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!hostInput.trim() || loading) return;
    setError(null);
    setLoading(true);
    try {
      const profile = await performHandshake(hostInput, allowInsecureLocal);
      onConnected(profile);
    } catch (err) {
      if (err instanceof HandshakeError) {
        setError(err.message);
      } else {
        setError('连不上这台服务器，检查地址或网络');
      }
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="center-screen">
      <div className="auth-card">
        <div className="brand-header">
          <div className="brand-badge">青</div>
          <h1 className="brand-title">连接一台青屿服务器</h1>
          <p className="brand-subtitle">青屿 Qingyu IM · Windows 桌面端</p>
        </div>

        <form onSubmit={handleSubmit}>
          <div className="field">
            <label htmlFor="server-host">服务器地址</label>
            <input
              id="server-host"
              className="input"
              type="text"
              placeholder="例如：qy.example.com"
              value={hostInput}
              onChange={(e) => setHostInput(e.target.value)}
              disabled={loading}
              autoFocus
            />
            <div className="field-hint">
              只填域名即可，自动补全 https://，请求 GET /api/handshake（5 秒超时）
            </div>
          </div>

          <button
            type="submit"
            className="btn-primary"
            disabled={!hostInput.trim() || loading}
          >
            {loading ? <Loader2 size={16} /> : <ArrowRight size={16} />}
            <span>{loading ? '正在握手验证...' : '下一步'}</span>
          </button>
        </form>

        {error && (
          <div className="alert-error" role="alert">
            <AlertCircle size={16} style={{ flexShrink: 0, marginTop: 2 }} />
            <span>{error}</span>
          </div>
        )}

        {history.length > 0 && (
          <div className="history-list">
            <div className="history-title">最近连接过的服务器</div>
            <div className="history-chips">
              {history.map((item) => (
                <button
                  key={item.host}
                  type="button"
                  className="history-chip"
                  onClick={() => setHostInput(item.host)}
                  disabled={loading}
                >
                  <Globe size={12} style={{ verticalAlign: '-2px', marginRight: 4 }} />
                  {item.serverName} ({item.host})
                </button>
              ))}
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
