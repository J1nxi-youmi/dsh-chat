import React, { useState } from 'react';
import { AlertCircle, KeyRound, Loader2, LogIn, UserPlus } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { ServerProfile, SessionData } from '../types';

interface AuthScreenProps {
  server: ServerProfile;
  deviceName: string;
  onAuthenticated: (session: SessionData) => void;
  onSwitchServer: () => void;
}

export const AuthScreen: React.FC<AuthScreenProps> = ({
  server,
  deviceName,
  onAuthenticated,
  onSwitchServer,
}) => {
  const canRegister = server.register === 'invite' || server.register === 'open';
  const [mode, setMode] = useState<'login' | 'register'>('login');

  const [uidInput, setUidInput] = useState('');
  const [nickname, setNickname] = useState('');
  const [password, setPassword] = useState('');
  const [inviteCode, setInviteCode] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (loading) return;
    setError(null);

    const api = new QingyuApiClient(server.apiBase);

    if (mode === 'login') {
      const uid = Number(uidInput.trim());
      if (!Number.isInteger(uid) || uid <= 0) {
        setError('请输入有效的数字 UID（例如 10001）');
        return;
      }
      if (!password) {
        setError('请输入密码');
        return;
      }

      setLoading(true);
      try {
        const res = await api.login({
          uid,
          password,
          platform: 'win',
          device_name: deviceName,
        });
        onAuthenticated({
          uid: res.uid,
          token: res.token,
          deviceId: res.device_id,
          user: res.user,
        });
      } catch (err) {
        setError(err instanceof ApiError ? err.message : '登录失败，请稍后重试');
      } finally {
        setLoading(false);
      }
    } else {
      if (!nickname.trim()) {
        setError('请输入昵称');
        return;
      }
      if (password.length < 6) {
        setError('密码长度至少为 6 位');
        return;
      }
      if (server.register === 'invite' && !inviteCode.trim()) {
        setError('当前服务器需要填写邀请码');
        return;
      }

      setLoading(true);
      try {
        const res = await api.register({
          nickname: nickname.trim(),
          password,
          invite_code: inviteCode.trim() || undefined,
          platform: 'win',
          device_name: deviceName,
        });
        onAuthenticated({
          uid: res.uid,
          token: res.token,
          deviceId: res.device_id,
          user: res.user,
        });
      } catch (err) {
        setError(err instanceof ApiError ? err.message : '注册失败，请检查邀请码与信息');
      } finally {
        setLoading(false);
      }
    }
  };

  return (
    <div className="center-screen">
      <div className="auth-card">
        <div className="brand-header">
          <div className="brand-badge">{server.serverName.slice(0, 1) || '青'}</div>
          <h1 className="brand-title">{server.serverName}</h1>
          <p className="brand-subtitle mono">{server.host}</p>
        </div>

        {canRegister && (
          <div className="tab-row">
            <button
              type="button"
              className={`tab-btn ${mode === 'login' ? 'active' : ''}`}
              onClick={() => {
                setMode('login');
                setError(null);
              }}
            >
              登录
            </button>
            <button
              type="button"
              className={`tab-btn ${mode === 'register' ? 'active' : ''}`}
              onClick={() => {
                setMode('register');
                setError(null);
              }}
            >
              {server.register === 'invite' ? '邀请码注册' : '注册'}
            </button>
          </div>
        )}

        <form onSubmit={handleSubmit}>
          {mode === 'login' ? (
            <div className="field">
              <label htmlFor="login-uid">账号（UID）</label>
              <input
                id="login-uid"
                className="input mono"
                type="text"
                inputMode="numeric"
                placeholder="例如：10001"
                value={uidInput}
                onChange={(e) => setUidInput(e.target.value)}
                disabled={loading}
                autoFocus
              />
            </div>
          ) : (
            <>
              <div className="field">
                <label htmlFor="reg-nick">昵称</label>
                <input
                  id="reg-nick"
                  className="input"
                  type="text"
                  maxLength={32}
                  placeholder="请输入显示昵称"
                  value={nickname}
                  onChange={(e) => setNickname(e.target.value)}
                  disabled={loading}
                  autoFocus
                />
              </div>
              {server.register === 'invite' && (
                <div className="field">
                  <label htmlFor="reg-invite">
                    <KeyRound size={12} style={{ verticalAlign: '-2px', marginRight: 4 }} />
                    邀请码
                  </label>
                  <input
                    id="reg-invite"
                    className="input mono"
                    type="text"
                    placeholder="管理员签发的邀请码"
                    value={inviteCode}
                    onChange={(e) => setInviteCode(e.target.value)}
                    disabled={loading}
                  />
                </div>
              )}
            </>
          )}

          <div className="field">
            <label htmlFor="auth-pass">密码</label>
            <input
              id="auth-pass"
              className="input"
              type="password"
              placeholder={mode === 'login' ? '请输入登录密码' : '请设置至少 6 位密码'}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              disabled={loading}
            />
          </div>

          <button type="submit" className="btn-primary" disabled={loading}>
            {loading ? (
              <Loader2 size={16} />
            ) : mode === 'login' ? (
              <LogIn size={16} />
            ) : (
              <UserPlus size={16} />
            )}
            <span>
              {loading
                ? mode === 'login'
                  ? '正在登录...'
                  : '正在注册...'
                : mode === 'login'
                  ? '登录'
                  : '注册并登录'}
            </span>
          </button>
        </form>

        {error && (
          <div className="alert-error" role="alert">
            <AlertCircle size={16} style={{ flexShrink: 0, marginTop: 2 }} />
            <span>{error}</span>
          </div>
        )}

        <div className="card-footer">
          <button type="button" className="btn-link" onClick={onSwitchServer}>
            切换服务器
          </button>
        </div>
      </div>
    </div>
  );
};
