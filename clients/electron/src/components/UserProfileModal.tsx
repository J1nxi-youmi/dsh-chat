import React, { useEffect, useState } from 'react';
import { Loader2, MessageSquare, UserPlus, X } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { SearchUserResult } from '../types';
import { Avatar } from './Avatar';

interface UserProfileModalProps {
  api: QingyuApiClient;
  uid: number;
  myUid: number;
  fallbackName?: string;
  fallbackAvatar?: string;
  onClose: () => void;
  onOpenRoom: (roomId: string) => void;
  onNotify: (text: string) => void;
}

function roleLabel(role?: string): string {
  if (role === 'admin') return '管理员';
  if (role === 'bot') return 'Bot 机器人';
  return '普通成员';
}

export const UserProfileModal: React.FC<UserProfileModalProps> = ({
  api,
  uid,
  myUid,
  fallbackName,
  fallbackAvatar,
  onClose,
  onOpenRoom,
  onNotify,
}) => {
  const [profile, setProfile] = useState<SearchUserResult | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    void api
      .searchUser(uid)
      .then((res) => {
        if (!cancelled) setProfile(res.user);
      })
      .catch(() => undefined)
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [api, uid]);

  const displayName = profile?.nickname || fallbackName || `UID ${uid}`;
  const displayAvatar = profile?.avatar_url || fallbackAvatar || '';

  const handleStartDm = async () => {
    try {
      const res = await api.createDm(uid);
      onOpenRoom(res.id);
      onClose();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '无法开启私聊');
    }
  };

  const handleAddFriend = async () => {
    try {
      const res = await api.sendFriendRequest(uid);
      if (res.room_id) {
        onNotify('已成为好友并开启私聊');
        onOpenRoom(res.room_id);
        onClose();
      } else {
        onNotify('好友申请已发送');
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '发送好友申请失败');
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-box" style={{ maxWidth: 440 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2 className="modal-title">用户资料</h2>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="关闭">
            <X size={18} />
          </button>
        </div>

        <div className="modal-body">
          <div style={{ display: 'flex', alignItems: 'center', gap: 14, marginBottom: 16 }}>
            <Avatar name={displayName} src={api.resolveUrl(displayAvatar)} size={58} />
            <div>
              <div style={{ fontSize: 18, fontWeight: 700 }}>{displayName}</div>
              <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)', marginTop: 2 }}>
                UID: {uid} · {roleLabel(profile?.role)}
              </div>
            </div>
          </div>

          {loading ? (
            <div className="field-hint" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
              <Loader2 size={14} /> 正在加载详细资料...
            </div>
          ) : (
            <div className="list-card" style={{ flexDirection: 'column', alignItems: 'stretch', gap: 8 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>账号 UID</span>
                <span className="mono">{uid}</span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>身份角色</span>
                <span>{roleLabel(profile?.role)}</span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>注册时间</span>
                <span>
                  {profile?.created_at ? new Date(profile.created_at).toLocaleString() : '未知'}
                </span>
              </div>
              {uid !== myUid && profile?.role !== 'bot' && (
                <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                  <span style={{ color: 'var(--text-secondary)' }}>好友关系</span>
                  <span>
                    {profile?.friendship_status === 'accepted'
                      ? '已是好友'
                      : profile?.friendship_status === 'pending'
                        ? '申请处理中'
                        : '暂非好友'}
                  </span>
                </div>
              )}
            </div>
          )}

          {uid !== myUid && (
            <div style={{ marginTop: 16, display: 'flex', gap: 8 }}>
              <button
                type="button"
                className="btn-primary"
                style={{ flex: 1 }}
                onClick={() => void handleStartDm()}
              >
                <MessageSquare size={15} /> 发消息
              </button>
              {profile && profile.role !== 'bot' && profile.friendship_status !== 'accepted' && (
                <button
                  type="button"
                  className="btn-secondary"
                  style={{ height: 42 }}
                  onClick={() => void handleAddFriend()}
                >
                  <UserPlus size={15} /> 加好友
                </button>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
