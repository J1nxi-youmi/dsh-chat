import React, { useEffect, useRef, useState } from 'react';
import { Copy, KeyRound, Laptop, LogOut, Plus, Shield, Trash2, Upload, X } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { DeviceItem, InviteItem, ServerProfile, UserProfile } from '../types';
import { Avatar } from './Avatar';

interface SettingsModalProps {
  api: QingyuApiClient;
  server: ServerProfile;
  user: UserProfile;
  onClose: () => void;
  onUserUpdated: (user: UserProfile) => void;
  onLogout: () => void;
  onSwitchServer: () => void;
  onNotify: (text: string) => void;
}

export const SettingsModal: React.FC<SettingsModalProps> = ({
  api,
  server,
  user,
  onClose,
  onUserUpdated,
  onLogout,
  onSwitchServer,
  onNotify,
}) => {
  const isAdmin = user.uid === 10001 && user.role === 'admin';
  const [tab, setTab] = useState<'profile' | 'security' | 'devices' | 'invites'>('profile');

  // 资料
  const [nickname, setNickname] = useState(user.nickname);
  const [savingProfile, setSavingProfile] = useState(false);
  const avatarInputRef = useRef<HTMLInputElement>(null);

  // 改密
  const [oldPassword, setOldPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [savingPass, setSavingPass] = useState(false);

  // 设备
  const [devices, setDevices] = useState<DeviceItem[]>([]);

  // 邀请码（管理员 10001）
  const [invites, setInvites] = useState<InviteItem[]>([]);
  const [inviteHours, setInviteHours] = useState(72);

  useEffect(() => {
    if (tab === 'devices') {
      void loadDevices();
    } else if (tab === 'invites' && isAdmin) {
      void loadInvites();
    }
  }, [tab]);

  const loadDevices = async () => {
    try {
      const res = await api.getDevices();
      setDevices(res.items ?? []);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载设备失败');
    }
  };

  const loadInvites = async () => {
    try {
      const res = await api.listInvites();
      setInvites(res.items ?? []);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载邀请码失败');
    }
  };

  const handleSaveNickname = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!nickname.trim()) return;
    setSavingProfile(true);
    try {
      const updated = await api.updateNickname(nickname.trim());
      onUserUpdated(updated);
      onNotify('昵称已更新');
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '更新昵称失败');
    } finally {
      setSavingProfile(false);
    }
  };

  const handleAvatarChange = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    e.target.value = '';
    if (file.size > 2 * 1024 * 1024) {
      onNotify('头像大小不能超过 2MB');
      return;
    }
    setSavingProfile(true);
    try {
      const updated = await api.uploadAvatar(file);
      onUserUpdated(updated);
      onNotify('头像已更新');
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '头像上传失败');
    } finally {
      setSavingProfile(false);
    }
  };

  const handleChangePassword = async (e: React.FormEvent) => {
    e.preventDefault();
    if (newPassword.length < 6) {
      onNotify('新密码至少需要 6 位');
      return;
    }
    if (newPassword !== confirmPassword) {
      onNotify('两次输入的新密码不一致');
      return;
    }
    setSavingPass(true);
    try {
      await api.changePassword(oldPassword, newPassword);
      onNotify('密码已修改，所有设备需重新登录');
      onLogout();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '修改密码失败');
    } finally {
      setSavingPass(false);
    }
  };

  const handleRevokeDevice = async (deviceId: string) => {
    try {
      await api.revokeDevice(deviceId);
      onNotify('已吊销该设备登录态');
      await loadDevices();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '操作失败');
    }
  };

  const handleCreateInvite = async () => {
    try {
      const created = await api.createInvite(inviteHours);
      await navigator.clipboard?.writeText(created.code).catch(() => undefined);
      onNotify(`已生成邀请码并复制：${created.code}`);
      await loadInvites();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '生成邀请码失败');
    }
  };

  const handleDeleteInvite = async (code: string) => {
    try {
      await api.deleteInvite(code);
      onNotify('已作废该邀请码');
      await loadInvites();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '作废失败');
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-box" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2 className="modal-title">账号与设置</h2>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="关闭">
            <X size={18} />
          </button>
        </div>

        <div className="modal-body">
          <div className="tab-row">
            <button
              type="button"
              className={`tab-btn ${tab === 'profile' ? 'active' : ''}`}
              onClick={() => setTab('profile')}
            >
              资料
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'security' ? 'active' : ''}`}
              onClick={() => setTab('security')}
            >
              密码
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'devices' ? 'active' : ''}`}
              onClick={() => setTab('devices')}
            >
              设备
            </button>
            {isAdmin && (
              <button
                type="button"
                className={`tab-btn ${tab === 'invites' ? 'active' : ''}`}
                onClick={() => setTab('invites')}
              >
                邀请码
              </button>
            )}
          </div>

          {tab === 'profile' && (
            <div>
              <div className="list-card">
                <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
                  <Avatar name={user.nickname} src={api.resolveUrl(user.avatar_url)} size={52} />
                  <div>
                    <div style={{ fontWeight: 700, fontSize: 15 }}>{user.nickname}</div>
                    <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                      UID: {user.uid} · {user.role}
                    </div>
                    <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                      服务器：{server.serverName} ({server.host})
                    </div>
                  </div>
                </div>
                <div>
                  <input
                    ref={avatarInputRef}
                    type="file"
                    accept="image/png,image/jpeg,image/webp"
                    style={{ display: 'none' }}
                    onChange={handleAvatarChange}
                  />
                  <button
                    type="button"
                    className="btn-secondary"
                    onClick={() => avatarInputRef.current?.click()}
                    disabled={savingProfile}
                  >
                    <Upload size={14} /> 换头像
                  </button>
                </div>
              </div>

              <form onSubmit={handleSaveNickname} style={{ marginTop: 14 }}>
                <div className="field">
                  <label htmlFor="edit-nick">修改昵称</label>
                  <div style={{ display: 'flex', gap: 8 }}>
                    <input
                      id="edit-nick"
                      className="input"
                      maxLength={32}
                      value={nickname}
                      onChange={(e) => setNickname(e.target.value)}
                    />
                    <button type="submit" className="btn-secondary" disabled={savingProfile}>
                      保存
                    </button>
                  </div>
                </div>
              </form>

              <div
                style={{
                  marginTop: 20,
                  paddingTop: 14,
                  borderTop: '1px solid var(--border)',
                  display: 'flex',
                  justifyContent: 'space-between',
                }}
              >
                <button type="button" className="btn-secondary" onClick={onSwitchServer}>
                  切换服务器
                </button>
                <button type="button" className="btn-danger" onClick={onLogout}>
                  <LogOut size={14} /> 退出登录
                </button>
              </div>
            </div>
          )}

          {tab === 'security' && (
            <form onSubmit={handleChangePassword}>
              <div className="field">
                <label htmlFor="old-pass">当前密码</label>
                <input
                  id="old-pass"
                  className="input"
                  type="password"
                  value={oldPassword}
                  onChange={(e) => setOldPassword(e.target.value)}
                />
              </div>
              <div className="field">
                <label htmlFor="new-pass">新密码（至少 6 位）</label>
                <input
                  id="new-pass"
                  className="input"
                  type="password"
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                />
              </div>
              <div className="field">
                <label htmlFor="confirm-pass">确认新密码</label>
                <input
                  id="confirm-pass"
                  className="input"
                  type="password"
                  value={confirmPassword}
                  onChange={(e) => setConfirmPassword(e.target.value)}
                />
              </div>
              <div className="field-hint" style={{ marginBottom: 14 }}>
                修改密码后将吊销全部已登录设备凭证并断开 WebSocket，需要重新登录。
              </div>
              <button type="submit" className="btn-primary" disabled={savingPass}>
                <Shield size={16} /> 确认修改密码
              </button>
            </form>
          )}

          {tab === 'devices' && (
            <div>
              {devices.length === 0 ? (
                <div className="field-hint">暂无设备记录。</div>
              ) : (
                devices.map((dev) => (
                  <div key={dev.id} className="list-card">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <Laptop size={18} />
                      <div>
                        <div style={{ fontWeight: 600 }}>
                          {dev.device_name} ({dev.platform})
                          {dev.current && (
                            <span style={{ marginLeft: 6, fontSize: 12, color: 'var(--brand)' }}>
                              当前设备
                            </span>
                          )}
                        </div>
                        <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                          最近活跃：{new Date(dev.last_seen_at).toLocaleString()}
                        </div>
                      </div>
                    </div>
                    {!dev.current && (
                      <button
                        type="button"
                        className="btn-danger"
                        onClick={() => handleRevokeDevice(dev.id)}
                      >
                        吊销
                      </button>
                    )}
                  </div>
                ))
              )}
            </div>
          )}

          {tab === 'invites' && isAdmin && (
            <div>
              <div style={{ display: 'flex', gap: 8, marginBottom: 14, alignItems: 'center' }}>
                <KeyRound size={16} />
                <span>有效期（小时）：</span>
                <input
                  className="input mono"
                  type="number"
                  min={1}
                  max={720}
                  style={{ width: 90, height: 36 }}
                  value={inviteHours}
                  onChange={(e) => setInviteHours(Number(e.target.value) || 72)}
                />
                <button type="button" className="btn-secondary" onClick={handleCreateInvite}>
                  <Plus size={14} /> 生成邀请码
                </button>
              </div>

              {invites.length === 0 ? (
                <div className="field-hint">尚未生成任何邀请码。</div>
              ) : (
                invites.map((inv) => (
                  <div key={inv.code} className="list-card">
                    <div>
                      <div className="mono" style={{ fontWeight: 700 }}>
                        {inv.code}
                      </div>
                      <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                        状态：{inv.status}
                        {inv.used_by ? ` · 使用者 UID ${inv.used_by}` : ''}
                        {' · 过期：'}
                        {new Date(inv.expires_at).toLocaleString()}
                      </div>
                    </div>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button
                        type="button"
                        className="btn-secondary"
                        onClick={() => {
                          void navigator.clipboard?.writeText(inv.code);
                          onNotify('已复制邀请码');
                        }}
                      >
                        <Copy size={14} />
                      </button>
                      {!inv.used_by && (
                        <button
                          type="button"
                          className="btn-danger"
                          onClick={() => handleDeleteInvite(inv.code)}
                        >
                          <Trash2 size={14} />
                        </button>
                      )}
                    </div>
                  </div>
                ))
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
