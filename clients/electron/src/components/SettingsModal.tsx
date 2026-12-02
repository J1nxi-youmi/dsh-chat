import React, { useEffect, useRef, useState } from 'react';
import {
  CheckCircle2,
  Copy,
  Download,
  ExternalLink,
  KeyRound,
  Laptop,
  Loader2,
  LogOut,
  Plus,
  RefreshCw,
  Shield,
  Trash2,
  Upload,
  X,
} from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import { checkAppUpdate } from '../services/updater';
import type {
  AppPreferences,
  BotAccountItem,
  DeviceItem,
  InviteItem,
  ServerProfile,
  ThemeMode,
  UpdateCheckResult,
  UpdateProgressInfo,
  UserProfile,
} from '../types';
import { Avatar } from './Avatar';

interface SettingsModalProps {
  api: QingyuApiClient;
  server: ServerProfile;
  user: UserProfile;
  appVersion: string;
  prefs: AppPreferences;
  onPrefsChange: (prefs: AppPreferences) => void;
  onClose: () => void;
  onUserUpdated: (user: UserProfile) => void;
  onLogout: () => void;
  onSwitchServer: () => void;
  onNotify: (text: string) => void;
}

type SettingsTab = 'profile' | 'security' | 'devices' | 'invites' | 'bots' | 'appearance' | 'about';

export const SettingsModal: React.FC<SettingsModalProps> = ({
  api,
  server,
  user,
  appVersion,
  prefs,
  onPrefsChange,
  onClose,
  onUserUpdated,
  onLogout,
  onSwitchServer,
  onNotify,
}) => {
  const isAdmin = user.uid === 10001 && user.role === 'admin';
  const [tab, setTab] = useState<SettingsTab>('profile');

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

  // Bot 账号管理（管理员 10001）
  const [bots, setBots] = useState<BotAccountItem[]>([]);
  const [newBotName, setNewBotName] = useState('');
  const [creatingBot, setCreatingBot] = useState(false);
  const [editingBotUid, setEditingBotUid] = useState<number | null>(null);
  const [editingBotName, setEditingBotName] = useState('');
  const [latestBotSecret, setLatestBotSecret] = useState<{
    uid: number;
    nickname: string;
    token: string;
    password?: string;
  } | null>(null);
  const botAvatarInputRef = useRef<HTMLInputElement>(null);
  const [avatarTargetBotUid, setAvatarTargetBotUid] = useState<number | null>(null);

  // 关于与更新
  const [checkingUpdate, setCheckingUpdate] = useState(false);
  const [updateInfo, setUpdateInfo] = useState<UpdateCheckResult | null>(null);
  const [updateError, setUpdateError] = useState<string | null>(null);
  const [installingUpdate, setInstallingUpdate] = useState(false);
  const [updateProgress, setUpdateProgress] = useState<UpdateProgressInfo | null>(null);

  useEffect(() => {
    if (!window.qingyuAPI?.onUpdateProgress) return;
    return window.qingyuAPI.onUpdateProgress((progress) => {
      setUpdateProgress(progress);
      if (progress.phase === 'error') {
        setInstallingUpdate(false);
        setUpdateError(progress.message);
      }
    });
  }, []);

  useEffect(() => {
    if (tab === 'devices') {
      void loadDevices();
    } else if (tab === 'invites' && isAdmin) {
      void loadInvites();
    } else if (tab === 'bots' && isAdmin) {
      void loadBots();
    } else if (tab === 'about' && !updateInfo && !checkingUpdate) {
      void handleCheckUpdate();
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

  const loadBots = async () => {
    try {
      const res = await api.listBots();
      setBots(res.items ?? []);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载 Bot 列表失败');
    }
  };

  const handleCreateBot = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newBotName.trim() || creatingBot) return;
    setCreatingBot(true);
    try {
      const res = await api.createBot(newBotName.trim());
      setNewBotName('');
      setLatestBotSecret({
        uid: res.bot.uid,
        nickname: res.bot.nickname,
        token: res.token,
        password: res.password,
      });
      await navigator.clipboard?.writeText(res.token).catch(() => undefined);
      onNotify(`已创建 Bot #${res.bot.uid}，Token 已复制`);
      await loadBots();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '创建 Bot 失败');
    } finally {
      setCreatingBot(false);
    }
  };

  const handleSaveBotName = async (uid: number) => {
    if (!editingBotName.trim()) return;
    try {
      await api.updateBotNickname(uid, editingBotName.trim());
      setEditingBotUid(null);
      onNotify('Bot 昵称已更新');
      await loadBots();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '更新 Bot 昵称失败');
    }
  };

  const handleBotAvatarSelected = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    const targetUid = avatarTargetBotUid;
    setAvatarTargetBotUid(null);
    if (!file || !targetUid) return;
    if (file.size > 2 * 1024 * 1024) {
      onNotify('头像大小不能超过 2MB');
      return;
    }
    try {
      await api.uploadBotAvatar(targetUid, file);
      onNotify('Bot 头像已更新');
      await loadBots();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '上传 Bot 头像失败');
    }
  };

  const handleIssueBotToken = async (bot: BotAccountItem) => {
    try {
      const res = await api.issueBotToken(bot.uid, `bot-${bot.uid}`);
      setLatestBotSecret({
        uid: bot.uid,
        nickname: bot.nickname,
        token: res.token,
      });
      await navigator.clipboard?.writeText(res.token).catch(() => undefined);
      onNotify(`已为 Bot #${bot.uid} 签发新 Token 并复制`);
      await loadBots();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '签发 Token 失败');
    }
  };

  const handleDeleteBot = async (uid: number) => {
    try {
      await api.deleteBot(uid);
      if (latestBotSecret?.uid === uid) setLatestBotSecret(null);
      onNotify(`已删除 Bot #${uid}`);
      await loadBots();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '删除 Bot 失败');
    }
  };

  const handleCheckUpdate = async () => {
    setCheckingUpdate(true);
    setUpdateError(null);
    try {
      const res = await checkAppUpdate(appVersion);
      setUpdateInfo(res);
    } catch (err) {
      setUpdateError(err instanceof Error ? err.message : '检查更新失败，请检查网络');
    } finally {
      setCheckingUpdate(false);
    }
  };

  const handleAutoInstallUpdate = async () => {
    if (!updateInfo?.installerAsset || installingUpdate) return;
    if (!window.qingyuAPI?.downloadAndInstallUpdate) {
      openUrl(updateInfo.installerAsset.downloadUrl);
      return;
    }
    setInstallingUpdate(true);
    setUpdateError(null);
    setUpdateProgress({
      phase: 'downloading',
      percent: 0,
      message: '准备下载更新安装包...',
    });
    const res = await window.qingyuAPI.downloadAndInstallUpdate({
      url: updateInfo.installerAsset.downloadUrl,
      filename: updateInfo.installerAsset.name,
      expectedSha256: updateInfo.installerAsset.sha256,
    });
    if (!res.ok) {
      setInstallingUpdate(false);
      setUpdateError(res.error || '自动更新失败，请稍后重试或手动下载');
    }
  };

  const openUrl = (url: string) => {
    if (window.qingyuAPI) {
      void window.qingyuAPI.openExternal(url);
    } else {
      window.open(url, '_blank', 'noopener,noreferrer');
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

  const setTheme = (theme: ThemeMode) => {
    onPrefsChange({ ...prefs, theme });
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
          <div className="tab-row" style={{ flexWrap: 'wrap' }}>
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
              <>
                <button
                  type="button"
                  className={`tab-btn ${tab === 'invites' ? 'active' : ''}`}
                  onClick={() => setTab('invites')}
                >
                  邀请码
                </button>
                <button
                  type="button"
                  className={`tab-btn ${tab === 'bots' ? 'active' : ''}`}
                  onClick={() => setTab('bots')}
                >
                  Bot
                </button>
              </>
            )}
            <button
              type="button"
              className={`tab-btn ${tab === 'appearance' ? 'active' : ''}`}
              onClick={() => setTab('appearance')}
            >
              外观
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'about' ? 'active' : ''}`}
              onClick={() => setTab('about')}
            >
              更新
            </button>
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

          {tab === 'bots' && isAdmin && (
            <div>
              <input
                ref={botAvatarInputRef}
                type="file"
                accept="image/png,image/jpeg,image/webp"
                style={{ display: 'none' }}
                onChange={(e) => void handleBotAvatarSelected(e)}
              />

              <form
                onSubmit={handleCreateBot}
                style={{ display: 'flex', gap: 8, marginBottom: 14 }}
              >
                <input
                  className="input"
                  placeholder="输入新 Bot 昵称（如 DSH、小青）"
                  maxLength={32}
                  value={newBotName}
                  onChange={(e) => setNewBotName(e.target.value)}
                />
                <button type="submit" className="btn-secondary" disabled={creatingBot}>
                  <Plus size={14} /> 创建 Bot
                </button>
              </form>

              {latestBotSecret && (
                <div className="alert-info" style={{ marginTop: 0, marginBottom: 14 }}>
                  <div style={{ fontWeight: 700, marginBottom: 4 }}>
                    Bot #{latestBotSecret.uid}（{latestBotSecret.nickname}）接入凭证（仅显示一次）：
                  </div>
                  <div className="mono" style={{ fontSize: 12, wordBreak: 'break-all' }}>
                    TOKEN: {latestBotSecret.token}
                  </div>
                  {latestBotSecret.password && (
                    <div className="mono" style={{ fontSize: 12, marginTop: 2 }}>
                      登录密码: {latestBotSecret.password}
                    </div>
                  )}
                  <div style={{ marginTop: 8 }}>
                    <button
                      type="button"
                      className="btn-secondary"
                      style={{ height: 28, fontSize: 12 }}
                      onClick={() => {
                        void navigator.clipboard?.writeText(latestBotSecret.token);
                        onNotify('已复制 Bot Token');
                      }}
                    >
                      <Copy size={12} /> 复制 Token
                    </button>
                  </div>
                </div>
              )}

              {bots.length === 0 ? (
                <div className="field-hint">
                  暂无 Bot 账号，输入昵称点击「创建 Bot」即可在 90001+ 号段生成并获取接入 Token。
                </div>
              ) : (
                bots.map((bot) => (
                  <div
                    key={bot.uid}
                    className="list-card"
                    style={{ flexDirection: 'column', alignItems: 'stretch', gap: 8 }}
                  >
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        gap: 10,
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                        <Avatar
                          name={bot.nickname}
                          src={api.resolveUrl(bot.avatar_url)}
                          size={40}
                        />
                        <div>
                          <div style={{ fontWeight: 600 }}>{bot.nickname}</div>
                          <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                            UID: {bot.uid} · 已签发 Token: {bot.device_count}
                          </div>
                        </div>
                      </div>
                      <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                        <button
                          type="button"
                          className="btn-secondary"
                          style={{ height: 30, padding: '0 8px', fontSize: 12 }}
                          onClick={() => {
                            setEditingBotUid(editingBotUid === bot.uid ? null : bot.uid);
                            setEditingBotName(bot.nickname);
                          }}
                        >
                          改名
                        </button>
                        <button
                          type="button"
                          className="btn-secondary"
                          style={{ height: 30, padding: '0 8px', fontSize: 12 }}
                          onClick={() => {
                            setAvatarTargetBotUid(bot.uid);
                            botAvatarInputRef.current?.click();
                          }}
                        >
                          <Upload size={12} /> 换头像
                        </button>
                        <button
                          type="button"
                          className="btn-secondary"
                          style={{ height: 30, padding: '0 8px', fontSize: 12 }}
                          onClick={() => void handleIssueBotToken(bot)}
                        >
                          <KeyRound size={12} /> 签 Token
                        </button>
                        <button
                          type="button"
                          className="btn-danger"
                          style={{ height: 30, padding: '0 8px', fontSize: 12 }}
                          onClick={() => void handleDeleteBot(bot.uid)}
                        >
                          <Trash2 size={12} />
                        </button>
                      </div>
                    </div>

                    {editingBotUid === bot.uid && (
                      <div style={{ display: 'flex', gap: 8 }}>
                        <input
                          className="input"
                          style={{ height: 32 }}
                          maxLength={32}
                          value={editingBotName}
                          onChange={(e) => setEditingBotName(e.target.value)}
                        />
                        <button
                          type="button"
                          className="btn-secondary"
                          style={{ height: 32 }}
                          onClick={() => void handleSaveBotName(bot.uid)}
                        >
                          保存
                        </button>
                      </div>
                    )}
                  </div>
                ))
              )}
            </div>
          )}

          {tab === 'appearance' && (
            <div>
              <div className="field">
                <label>主题配色</label>
                <div className="tab-row">
                  <button
                    type="button"
                    className={`tab-btn ${prefs.theme === 'system' ? 'active' : ''}`}
                    onClick={() => setTheme('system')}
                  >
                    跟随系统
                  </button>
                  <button
                    type="button"
                    className={`tab-btn ${prefs.theme === 'light' ? 'active' : ''}`}
                    onClick={() => setTheme('light')}
                  >
                    浅色模式
                  </button>
                  <button
                    type="button"
                    className={`tab-btn ${prefs.theme === 'dark' ? 'active' : ''}`}
                    onClick={() => setTheme('dark')}
                  >
                    深色模式
                  </button>
                </div>
              </div>

              <label className="switch-row" style={{ cursor: 'pointer' }}>
                <div>
                  <div style={{ fontWeight: 600 }}>关闭窗口时最小化到系统托盘</div>
                  <div className="field-hint" style={{ marginTop: 2 }}>
                    开启后点击右上角关闭按钮将驻留托盘后台，保持实时收消息与桌面通知
                  </div>
                </div>
                <input
                  type="checkbox"
                  checked={prefs.minimizeToTray}
                  onChange={(e) =>
                    onPrefsChange({ ...prefs, minimizeToTray: e.target.checked })
                  }
                />
              </label>
            </div>
          )}

          {tab === 'about' && (
            <div>
              <div className="list-card">
                <div>
                  <div style={{ fontWeight: 700, fontSize: 15 }}>青屿（Qingyu IM）Windows 桌面端</div>
                  <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                    当前版本：v{appVersion}
                    {updateInfo ? ` · 最新版本：v${updateInfo.latestVersion}` : ''}
                  </div>
                </div>
                <button
                  type="button"
                  className="btn-secondary"
                  disabled={checkingUpdate}
                  onClick={() => void handleCheckUpdate()}
                >
                  {checkingUpdate ? <Loader2 size={14} /> : <RefreshCw size={14} />}
                  <span>{checkingUpdate ? '检查中...' : '检查更新'}</span>
                </button>
              </div>

              {updateError && <div className="alert-error">{updateError}</div>}

              {updateInfo && (
                <div style={{ marginTop: 12 }}>
                  <div className="alert-info" style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <CheckCircle2 size={16} />
                    <span>
                      {updateInfo.hasUpdate
                        ? `发现新版本 v${updateInfo.latestVersion}，建议下载更新`
                        : `当前已是最新版本（v${updateInfo.latestVersion}）`}
                    </span>
                  </div>

                  <div className="release-notes-box">{updateInfo.notes}</div>

                  {updateProgress && updateProgress.phase !== 'error' && (
                    <div className="update-progress-card">
                      <div className="update-progress-head">
                        <span>{updateProgress.message}</span>
                        <span className="mono">
                          {updateProgress.totalBytes && updateProgress.totalBytes > 0
                            ? `${((updateProgress.receivedBytes || 0) / 1024 / 1024).toFixed(1)} / ${(updateProgress.totalBytes / 1024 / 1024).toFixed(1)} MB`
                            : `${updateProgress.percent}%`}
                        </span>
                      </div>
                      <div className="update-progress-track">
                        <div
                          className="update-progress-fill"
                          style={{ width: `${Math.min(100, Math.max(0, updateProgress.percent))}%` }}
                        />
                      </div>
                    </div>
                  )}

                  <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
                    {updateInfo.installerAsset && (
                      <button
                        type="button"
                        className="btn-primary"
                        style={{ flex: 1 }}
                        disabled={installingUpdate}
                        onClick={() => void handleAutoInstallUpdate()}
                      >
                        {installingUpdate ? <Loader2 size={15} /> : <Download size={15} />}
                        <span>
                          {installingUpdate
                            ? '正在自动更新...'
                            : updateInfo.hasUpdate
                              ? '立即更新（自动下载并安装）'
                              : '重新下载并覆盖安装'}
                        </span>
                      </button>
                    )}
                    {updateInfo.portableAsset && (
                      <button
                        type="button"
                        className="btn-secondary"
                        disabled={installingUpdate}
                        onClick={() => openUrl(updateInfo.portableAsset!.downloadUrl)}
                      >
                        <Download size={14} /> 便携版
                      </button>
                    )}
                    <button
                      type="button"
                      className="btn-secondary"
                      onClick={() => openUrl(updateInfo.releaseUrl)}
                    >
                      <ExternalLink size={14} /> Release 页面
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
