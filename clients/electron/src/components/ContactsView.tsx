import React, { useEffect, useState } from 'react';
import { Check, MessageSquare, Search, UserPlus, Users } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { FriendsOverview, SearchUserResult } from '../types';
import { Avatar } from './Avatar';

interface ContactsViewProps {
  api: QingyuApiClient;
  myUid: number;
  onOpenRoom: (roomId: string) => void;
  onNotify: (text: string) => void;
  onPendingCountChange: (count: number) => void;
}

type ContactSection = 'friends' | 'requests' | 'search' | 'group';

export const ContactsView: React.FC<ContactsViewProps> = ({
  api,
  myUid,
  onOpenRoom,
  onNotify,
  onPendingCountChange,
}) => {
  const [section, setSection] = useState<ContactSection>('friends');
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

  // 新建群聊
  const [groupTitle, setGroupTitle] = useState('');
  const [selectedUids, setSelectedUids] = useState<number[]>([]);

  const loadFriends = async () => {
    setLoading(true);
    try {
      const data = await api.getFriends();
      const normalized: FriendsOverview = {
        friends: data.friends ?? [],
        incoming_requests: data.incoming_requests ?? [],
        outgoing_requests: data.outgoing_requests ?? [],
      };
      setOverview(normalized);
      onPendingCountChange(normalized.incoming_requests.length);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载联系人失败');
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
      setGroupTitle('');
      setSelectedUids([]);
      onOpenRoom(res.id);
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
    <div className="contacts-pane">
      {/* 中间栏：联系人分类与列表 */}
      <aside className="sidebar" style={{ width: 276 }}>
        <div className="sidebar-top">
          <div style={{ fontWeight: 700, fontSize: 15 }}>联系人</div>
        </div>

        <div className="room-list" style={{ paddingTop: 10 }}>
          <button
            type="button"
            className={`room-item ${section === 'requests' ? 'active' : ''}`}
            onClick={() => setSection('requests')}
          >
            <UserPlus size={18} />
            <div className="room-body">
              <div className="room-head">
                <span className="room-title">新的朋友</span>
                {overview.incoming_requests.length > 0 && (
                  <span className="unread-pill">{overview.incoming_requests.length}</span>
                )}
              </div>
              <div className="room-preview">查看与处理好友申请</div>
            </div>
          </button>

          <button
            type="button"
            className={`room-item ${section === 'search' ? 'active' : ''}`}
            onClick={() => setSection('search')}
          >
            <Search size={18} />
            <div className="room-body">
              <div className="room-title">搜索 UID 加好友</div>
              <div className="room-preview">按数字 UID 查找用户或 Bot</div>
            </div>
          </button>

          <button
            type="button"
            className={`room-item ${section === 'group' ? 'active' : ''}`}
            onClick={() => setSection('group')}
          >
            <Users size={18} />
            <div className="room-body">
              <div className="room-title">新建群聊</div>
              <div className="room-preview">邀请好友一起聊天</div>
            </div>
          </button>

          <div className="history-title" style={{ padding: '12px 10px 6px' }}>
            我的好友（{overview.friends.length}）
          </div>

          {overview.friends.length === 0 ? (
            <div className="field-hint" style={{ padding: '6px 10px' }}>
              暂无好友
            </div>
          ) : (
            overview.friends.map((f) => (
              <button
                key={f.uid}
                type="button"
                className={`room-item ${section === 'friends' ? '' : ''}`}
                onClick={() => (f.room_id ? onOpenRoom(f.room_id) : void handleStartDm(f.uid))}
              >
                <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={36} />
                <div className="room-body">
                  <div className="room-title">{f.nickname}</div>
                  <div className="room-preview mono">UID: {f.uid}</div>
                </div>
              </button>
            ))
          )}
        </div>
      </aside>

      {/* 右侧联系人操作工作区 */}
      <main className="contacts-detail">
        {section === 'friends' && (
          <div className="contacts-card">
            <h2 style={{ margin: '0 0 12px', fontSize: 17 }}>我的好友（{overview.friends.length}）</h2>
            {loading && overview.friends.length === 0 ? (
              <div className="field-hint">正在加载...</div>
            ) : overview.friends.length === 0 ? (
              <div className="field-hint">
                暂无好友，点击左侧「搜索 UID 加好友」即可查找并添加联系人。
              </div>
            ) : (
              overview.friends.map((f) => (
                <div key={f.uid} className="list-card">
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={38} />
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
                    onClick={() => (f.room_id ? onOpenRoom(f.room_id) : void handleStartDm(f.uid))}
                  >
                    <MessageSquare size={14} /> 发消息
                  </button>
                </div>
              ))
            )}
          </div>
        )}

        {section === 'requests' && (
          <div className="contacts-card">
            <h2 style={{ margin: '0 0 12px', fontSize: 17 }}>
              收到的好友申请（{overview.incoming_requests.length}）
            </h2>
            {overview.incoming_requests.length === 0 ? (
              <div className="field-hint">暂无待处理的好友申请。</div>
            ) : (
              overview.incoming_requests.map((req) => {
                const name = req.user?.nickname || req.nickname || `UID ${req.requester_uid}`;
                const avatar = req.user?.avatar_url || req.avatar_url || '';
                return (
                  <div key={String(req.id)} className="list-card">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <Avatar name={name} src={api.resolveUrl(avatar)} size={38} />
                      <div>
                        <div style={{ fontWeight: 600 }}>
                          {name}{' '}
                          <span className="mono" style={{ fontSize: 12, opacity: 0.7 }}>
                            #{req.requester_uid}
                          </span>
                        </div>
                        {req.note && (
                          <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                            {req.note}
                          </div>
                        )}
                      </div>
                    </div>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button
                        type="button"
                        className="btn-secondary"
                        onClick={() => void handleAccept(req.id)}
                      >
                        <Check size={14} /> 同意
                      </button>
                      <button
                        type="button"
                        className="btn-danger"
                        onClick={() => void handleReject(req.id)}
                      >
                        拒绝
                      </button>
                    </div>
                  </div>
                );
              })
            )}
          </div>
        )}

        {section === 'search' && (
          <div className="contacts-card">
            <h2 style={{ margin: '0 0 12px', fontSize: 17 }}>按 UID 搜索用户</h2>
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
                      name={searchResult.nickname}
                      src={api.resolveUrl(searchResult.avatar_url)}
                      size={42}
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
                        onClick={() => void handleStartDm(searchResult.uid)}
                      >
                        <MessageSquare size={14} /> 私聊
                      </button>
                      {searchResult.friendship_status !== 'accepted' &&
                        searchResult.role !== 'bot' && (
                          <button
                            type="button"
                            className="btn-secondary"
                            onClick={() => void handleSendFriendRequest(searchResult.uid)}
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

        {section === 'group' && (
          <div className="contacts-card">
            <h2 style={{ margin: '0 0 12px', fontSize: 17 }}>新建群聊</h2>
            <form onSubmit={handleCreateGroup}>
              <div className="field">
                <label htmlFor="contacts-group-title">群聊名称</label>
                <input
                  id="contacts-group-title"
                  className="input"
                  placeholder="输入群聊名称"
                  maxLength={40}
                  value={groupTitle}
                  onChange={(e) => setGroupTitle(e.target.value)}
                />
              </div>

              <div className="field">
                <label>选择初始群成员</label>
                {overview.friends.length === 0 ? (
                  <div className="field-hint">当前暂无好友可选，也可以先直接建群。</div>
                ) : (
                  overview.friends.map((f) => (
                    <label key={f.uid} className="list-card" style={{ cursor: 'pointer' }}>
                      <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                        <input
                          type="checkbox"
                          checked={selectedUids.includes(f.uid)}
                          onChange={() => toggleSelectUid(f.uid)}
                        />
                        <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={32} />
                        <span>
                          {f.nickname}{' '}
                          <span className="mono" style={{ opacity: 0.7 }}>
                            #{f.uid}
                          </span>
                        </span>
                      </div>
                    </label>
                  ))
                )}
              </div>

              <button type="submit" className="btn-primary">
                <Users size={16} /> 创建群聊
              </button>
            </form>
          </div>
        )}
      </main>
    </div>
  );
};
