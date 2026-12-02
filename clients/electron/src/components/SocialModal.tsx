import React, { useEffect, useState } from 'react';
import { Check, MessageSquare, Search, UserPlus, Users, X } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { FriendsOverview, SearchUserResult } from '../types';
import { Avatar } from './Avatar';

interface SocialModalProps {
  api: QingyuApiClient;
  myUid: number;
  onClose: () => void;
  onOpenRoom: (roomId: string) => void;
  onNotify: (text: string) => void;
}

export const SocialModal: React.FC<SocialModalProps> = ({
  api,
  myUid,
  onClose,
  onOpenRoom,
  onNotify,
}) => {
  const [tab, setTab] = useState<'friends' | 'search' | 'group'>('friends');
  const [overview, setOverview] = useState<FriendsOverview>({
    friends: [],
    incoming_requests: [],
    outgoing_requests: [],
  });
  const [loading, setLoading] = useState(false);

  // 搜索 UID
  const [searchUid, setSearchUid] = useState('');
  const [searchNote, setSearchNote] = useState('');
  const [searchResult, setSearchResult] = useState<SearchUserResult | null>(null);
  const [searchDone, setSearchDone] = useState(false);

  // 创建群聊
  const [groupTitle, setGroupTitle] = useState('');
  const [selectedUids, setSelectedUids] = useState<number[]>([]);

  const loadFriends = async () => {
    setLoading(true);
    try {
      const data = await api.getFriends();
      setOverview({
        friends: data.friends ?? [],
        incoming_requests: data.incoming_requests ?? [],
        outgoing_requests: data.outgoing_requests ?? [],
      });
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载好友列表失败');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void loadFriends();
  }, []);

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    const uid = Number(searchUid.trim());
    if (!Number.isInteger(uid) || uid <= 0) {
      onNotify('请输入有效的数字 UID');
      return;
    }
    setLoading(true);
    setSearchDone(false);
    try {
      const res = await api.searchUser(uid);
      setSearchResult(res.user);
      setSearchDone(true);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '搜索失败');
    } finally {
      setLoading(false);
    }
  };

  const handleSendFriendRequest = async (targetUid: number) => {
    try {
      const res = await api.sendFriendRequest(targetUid, searchNote.trim());
      if (res.room_id) {
        onNotify('已成为好友并开启会话');
        onOpenRoom(res.room_id);
        onClose();
      } else {
        onNotify('好友申请已发送');
        void loadFriends();
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '发送申请失败');
    }
  };

  const handleAccept = async (reqId: string | number) => {
    try {
      const res = await api.acceptFriendRequest({ request_id: reqId });
      onNotify('已同意好友申请');
      await loadFriends();
      if (res.room_id) {
        onOpenRoom(res.room_id);
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '操作失败');
    }
  };

  const handleReject = async (reqId: string | number) => {
    try {
      await api.rejectFriendRequest(reqId);
      onNotify('已拒绝申请');
      await loadFriends();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '操作失败');
    }
  };

  const handleStartDm = async (targetUid: number) => {
    try {
      const res = await api.createDm(targetUid);
      onOpenRoom(res.id);
      onClose();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '无法开启私聊');
    }
  };

  const handleCreateGroup = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!groupTitle.trim()) {
      onNotify('请输入群名称');
      return;
    }
    try {
      const res = await api.createGroup(groupTitle.trim(), selectedUids);
      onNotify(`群聊「${res.title}」已创建（GID: ${res.gid}）`);
      onOpenRoom(res.id);
      onClose();
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '建群失败');
    }
  };

  const toggleSelectUid = (uid: number) => {
    setSelectedUids((prev) =>
      prev.includes(uid) ? prev.filter((item) => item !== uid) : [...prev, uid],
    );
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-box" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2 className="modal-title">联系人与群聊</h2>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="关闭">
            <X size={18} />
          </button>
        </div>

        <div className="modal-body">
          <div className="tab-row">
            <button
              type="button"
              className={`tab-btn ${tab === 'friends' ? 'active' : ''}`}
              onClick={() => setTab('friends')}
            >
              好友与申请 ({overview.incoming_requests.length})
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'search' ? 'active' : ''}`}
              onClick={() => setTab('search')}
            >
              搜索 UID
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'group' ? 'active' : ''}`}
              onClick={() => setTab('group')}
            >
              新建群聊
            </button>
          </div>

          {tab === 'friends' && (
            <div>
              {overview.incoming_requests.length > 0 && (
                <div style={{ marginBottom: 16 }}>
                  <div className="history-title">收到的好友申请</div>
                  {overview.incoming_requests.map((req) => {
                    const name = req.user?.nickname || req.nickname || `UID ${req.requester_uid}`;
                    const avatar = req.user?.avatar_url || req.avatar_url || '';
                    return (
                      <div key={String(req.id)} className="list-card">
                        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                          <Avatar name={name} src={api.resolveUrl(avatar)} size={36} />
                          <div>
                            <div style={{ fontWeight: 600 }}>
                              {name} <span className="mono" style={{ fontSize: 12, opacity: 0.7 }}>#{req.requester_uid}</span>
                            </div>
                            {req.note && <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>{req.note}</div>}
                          </div>
                        </div>
                        <div style={{ display: 'flex', gap: 6 }}>
                          <button type="button" className="btn-secondary" onClick={() => handleAccept(req.id)}>
                            <Check size={14} /> 同意
                          </button>
                          <button type="button" className="btn-danger" onClick={() => handleReject(req.id)}>
                            拒绝
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}

              <div className="history-title">我的好友（{overview.friends.length}）</div>
              {loading && overview.friends.length === 0 ? (
                <div className="field-hint">正在加载...</div>
              ) : overview.friends.length === 0 ? (
                <div className="field-hint">暂无好友，可切换到「搜索 UID」添加好友。</div>
              ) : (
                overview.friends.map((f) => (
                  <div key={f.uid} className="list-card">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={36} />
                      <div>
                        <div style={{ fontWeight: 600 }}>{f.nickname}</div>
                        <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                          UID: {f.uid}
                        </div>
                      </div>
                    </div>
                    <button
                      type="button"
                      className="btn-secondary"
                      onClick={() => (f.room_id ? (onOpenRoom(f.room_id), onClose()) : handleStartDm(f.uid))}
                    >
                      <MessageSquare size={14} /> 发消息
                    </button>
                  </div>
                ))
              )}
            </div>
          )}

          {tab === 'search' && (
            <div>
              <form onSubmit={handleSearch} style={{ display: 'flex', gap: 8, marginBottom: 14 }}>
                <input
                  className="input mono"
                  placeholder="输入对方数字 UID，如 10002 或 90001"
                  value={searchUid}
                  onChange={(e) => setSearchUid(e.target.value)}
                />
                <button type="submit" className="btn-secondary" disabled={loading}>
                  <Search size={15} /> 搜索
                </button>
              </form>

              {searchDone && !searchResult && (
                <div className="field-hint">未找到该 UID 对应的用户。</div>
              )}

              {searchResult && (
                <div className="list-card" style={{ flexDirection: 'column', alignItems: 'stretch' }}>
                  <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <Avatar
                        name={searchResult.nickname}
                        src={api.resolveUrl(searchResult.avatar_url)}
                        size={40}
                      />
                      <div>
                        <div style={{ fontWeight: 600 }}>
                          {searchResult.nickname}
                          {searchResult.role === 'bot' ? ' [Bot]' : ''}
                        </div>
                        <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                          UID: {searchResult.uid}
                        </div>
                      </div>
                    </div>
                    {searchResult.uid !== myUid && (
                      <div style={{ display: 'flex', gap: 8 }}>
                        <button
                          type="button"
                          className="btn-secondary"
                          onClick={() => handleStartDm(searchResult.uid)}
                        >
                          <MessageSquare size={14} /> 私聊
                        </button>
                        {searchResult.friendship_status !== 'accepted' && searchResult.role !== 'bot' && (
                          <button
                            type="button"
                            className="btn-secondary"
                            onClick={() => handleSendFriendRequest(searchResult.uid)}
                          >
                            <UserPlus size={14} /> 加好友
                          </button>
                        )}
                      </div>
                    )}
                  </div>
                  {searchResult.uid !== myUid &&
                    searchResult.friendship_status !== 'accepted' &&
                    searchResult.role !== 'bot' && (
                      <input
                        className="input"
                        style={{ marginTop: 10, height: 34 }}
                        placeholder="验证留言（可选）"
                        value={searchNote}
                        onChange={(e) => setSearchNote(e.target.value)}
                      />
                    )}
                </div>
              )}
            </div>
          )}

          {tab === 'group' && (
            <form onSubmit={handleCreateGroup}>
              <div className="field">
                <label htmlFor="group-title">群聊名称</label>
                <input
                  id="group-title"
                  className="input"
                  placeholder="输入群聊名称"
                  maxLength={40}
                  value={groupTitle}
                  onChange={(e) => setGroupTitle(e.target.value)}
                />
              </div>

              <div className="field">
                <label>选择初始群成员（可多选，亦可建群后添加）</label>
                {overview.friends.length === 0 ? (
                  <div className="field-hint">当前暂无好友可选，直接创建仅含自己的群也可以。</div>
                ) : (
                  overview.friends.map((f) => {
                    const checked = selectedUids.includes(f.uid);
                    return (
                      <label key={f.uid} className="list-card" style={{ cursor: 'pointer' }}>
                        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                          <input
                            type="checkbox"
                            checked={checked}
                            onChange={() => toggleSelectUid(f.uid)}
                          />
                          <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={32} />
                          <span>
                            {f.nickname} <span className="mono" style={{ opacity: 0.7 }}>#{f.uid}</span>
                          </span>
                        </div>
                      </label>
                    );
                  })
                )}
              </div>

              <button type="submit" className="btn-primary">
                <Users size={16} /> 创建群聊
              </button>
            </form>
          )}
        </div>
      </div>
    </div>
  );
};
