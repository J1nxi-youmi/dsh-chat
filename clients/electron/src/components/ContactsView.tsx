import React, { useEffect, useState } from 'react';
import {
  Check,
  LogOut,
  MessageSquare,
  Plus,
  Search,
  UserMinus,
  UserPlus,
  Users,
} from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type {
  FriendItem,
  FriendsOverview,
  RoomItem,
  RoomMemberItem,
  SearchUserResult,
} from '../types';
import { Avatar } from './Avatar';

interface ContactsViewProps {
  api: QingyuApiClient;
  myUid: number;
  onOpenRoom: (roomId: string) => void;
  onNotify: (text: string) => void;
  onPendingCountChange: (count: number) => void;
}

type ContactSection = 'overview' | 'requests' | 'search' | 'group' | 'friend_detail' | 'group_detail';

function roleLabel(role?: string): string {
  if (role === 'owner') return '群主';
  if (role === 'admin') return '管理员';
  if (role === 'bot') return 'Bot 机器人';
  return '普通成员';
}

export const ContactsView: React.FC<ContactsViewProps> = ({
  api,
  myUid,
  onOpenRoom,
  onNotify,
  onPendingCountChange,
}) => {
  const [section, setSection] = useState<ContactSection>('overview');
  const [overview, setOverview] = useState<FriendsOverview>({
    friends: [],
    incoming_requests: [],
    outgoing_requests: [],
  });
  const [groups, setGroups] = useState<RoomItem[]>([]);
  const [loading, setLoading] = useState(false);

  // 选中的好友资料详情
  const [selectedFriend, setSelectedFriend] = useState<FriendItem | null>(null);
  const [friendProfile, setFriendProfile] = useState<SearchUserResult | null>(null);
  const [loadingFriendProfile, setLoadingFriendProfile] = useState(false);

  // 选中的群聊详情与成员管理
  const [selectedGroup, setSelectedGroup] = useState<RoomItem | null>(null);
  const [groupMembers, setGroupMembers] = useState<RoomMemberItem[]>([]);
  const [loadingGroupMembers, setLoadingGroupMembers] = useState(false);
  const [addMemberUidInput, setAddMemberUidInput] = useState('');
  const [selectedAddUids, setSelectedAddUids] = useState<number[]>([]);

  // 搜索 UID
  const [searchUid, setSearchUid] = useState('');
  const [searchNote, setSearchNote] = useState('');
  const [searchResult, setSearchResult] = useState<SearchUserResult | null>(null);
  const [searchDone, setSearchDone] = useState(false);

  // 新建群聊
  const [groupTitle, setGroupTitle] = useState('');
  const [selectedUids, setSelectedUids] = useState<number[]>([]);

  const loadAll = async () => {
    setLoading(true);
    try {
      const [friendsData, roomsData] = await Promise.all([api.getFriends(), api.getRooms()]);
      const normalized: FriendsOverview = {
        friends: friendsData.friends ?? [],
        incoming_requests: friendsData.incoming_requests ?? [],
        outgoing_requests: friendsData.outgoing_requests ?? [],
      };
      setOverview(normalized);
      onPendingCountChange(normalized.incoming_requests.length);
      const myGroups = (roomsData.items ?? []).filter((r) => r.type === 'group');
      setGroups(myGroups);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载联系人失败');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void loadAll();
  }, []);

  const handleSelectFriend = async (friend: FriendItem) => {
    setSelectedFriend(friend);
    setSelectedGroup(null);
    setSection('friend_detail');
    setFriendProfile(null);
    setLoadingFriendProfile(true);
    try {
      const res = await api.searchUser(friend.uid);
      setFriendProfile(res.user);
    } catch {
      // 回退到基础字段
    } finally {
      setLoadingFriendProfile(false);
    }
  };

  const loadGroupMembers = async (roomId: string) => {
    setLoadingGroupMembers(true);
    try {
      const res = await api.getRoomMembers(roomId);
      setGroupMembers(res.items ?? []);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载群成员失败');
    } finally {
      setLoadingGroupMembers(false);
    }
  };

  const handleSelectGroup = (group: RoomItem) => {
    setSelectedGroup(group);
    setSelectedFriend(null);
    setSelectedAddUids([]);
    setAddMemberUidInput('');
    setSection('group_detail');
    void loadGroupMembers(group.id);
  };

  const handleAddGroupMembers = async () => {
    if (!selectedGroup) return;
    const uids = new Set<number>(selectedAddUids);
    const manual = Number(addMemberUidInput.trim());
    if (addMemberUidInput.trim()) {
      if (!Number.isInteger(manual) || manual <= 0) {
        onNotify('请输入有效的数字 UID');
        return;
      }
      uids.add(manual);
    }
    if (uids.size === 0) {
      onNotify('请选择好友或输入要添加的 UID');
      return;
    }

    try {
      const res = await api.addGroupMembers(selectedGroup.id, Array.from(uids));
      setGroupMembers(res.items ?? []);
      setSelectedAddUids([]);
      setAddMemberUidInput('');
      onNotify(
        res.added_uids.length > 0
          ? `已成功添加 ${res.added_uids.length} 位成员进群`
          : '所选用户已在群聊中或不存在',
      );
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '添加群成员失败');
    }
  };

  const handleRemoveOrLeaveGroup = async (targetUid: number) => {
    if (!selectedGroup) return;
    try {
      await api.removeGroupMember(selectedGroup.id, targetUid);
      if (targetUid === myUid) {
        onNotify(`已退出群聊「${selectedGroup.title}」`);
        setSelectedGroup(null);
        setSection('overview');
        await loadAll();
      } else {
        onNotify(`已将 UID ${targetUid} 移出群聊`);
        await loadGroupMembers(selectedGroup.id);
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '操作失败');
    }
  };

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
        void loadAll();
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '发送申请失败');
    }
  };

  const handleAccept = async (reqId: string | number) => {
    try {
      const res = await api.acceptFriendRequest({ request_id: reqId });
      onNotify('已同意好友申请');
      await loadAll();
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
      await loadAll();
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
      await loadAll();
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

  const toggleSelectAddUid = (uid: number) => {
    setSelectedAddUids((prev) =>
      prev.includes(uid) ? prev.filter((item) => item !== uid) : [...prev, uid],
    );
  };

  const memberUidSet = new Set(groupMembers.map((m) => m.uid));
  const invitableFriends = overview.friends.filter((f) => !memberUidSet.has(f.uid));
  const myGroupRole = groupMembers.find((m) => m.uid === myUid)?.role || selectedGroup?.my_role;

  return (
    <div className="contacts-pane">
      {/* 中间栏：联系人分类、我的群聊、我的好友 */}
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

          {/* 我的群聊 */}
          <div className="history-title" style={{ padding: '12px 10px 6px' }}>
            我的群聊（{groups.length}）
          </div>
          {groups.length === 0 ? (
            <div className="field-hint" style={{ padding: '4px 10px' }}>
              暂无群聊
            </div>
          ) : (
            groups.map((g) => (
              <button
                key={g.id}
                type="button"
                className={`room-item ${
                  section === 'group_detail' && selectedGroup?.id === g.id ? 'active' : ''
                }`}
                onClick={() => handleSelectGroup(g)}
              >
                <Avatar name={g.title} src={api.resolveUrl(g.avatar_url)} size={36} />
                <div className="room-body">
                  <div className="room-title">{g.title || g.id}</div>
                  <div className="room-preview mono">{g.id}</div>
                </div>
              </button>
            ))
          )}

          {/* 我的好友 */}
          <div className="history-title" style={{ padding: '12px 10px 6px' }}>
            我的好友（{overview.friends.length}）
          </div>
          {overview.friends.length === 0 ? (
            <div className="field-hint" style={{ padding: '4px 10px' }}>
              暂无好友
            </div>
          ) : (
            overview.friends.map((f) => (
              <button
                key={f.uid}
                type="button"
                className={`room-item ${
                  section === 'friend_detail' && selectedFriend?.uid === f.uid ? 'active' : ''
                }`}
                onClick={() => void handleSelectFriend(f)}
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

      {/* 右侧详情与操作工作区 */}
      <main className="contacts-detail">
        {section === 'overview' && (
          <div className="contacts-card">
            <h2 style={{ margin: '0 0 10px', fontSize: 17 }}>联系人与群聊</h2>
            <div className="field-hint">
              点击左侧的好友可查看完整资料卡，点击群聊可查看并管理群成员。
            </div>
          </div>
        )}

        {section === 'friend_detail' && selectedFriend && (
          <div className="contacts-card">
            <div style={{ display: 'flex', alignItems: 'center', gap: 16, marginBottom: 18 }}>
              <Avatar
                name={friendProfile?.nickname || selectedFriend.nickname}
                src={api.resolveUrl(friendProfile?.avatar_url || selectedFriend.avatar_url)}
                size={64}
              />
              <div>
                <div style={{ fontSize: 19, fontWeight: 700 }}>
                  {friendProfile?.nickname || selectedFriend.nickname}
                </div>
                <div className="mono" style={{ fontSize: 13, color: 'var(--text-muted)', marginTop: 4 }}>
                  UID: {selectedFriend.uid} · {roleLabel(friendProfile?.role || selectedFriend.role)}
                </div>
              </div>
            </div>

            <div className="list-card" style={{ flexDirection: 'column', alignItems: 'stretch', gap: 8 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>账号 UID</span>
                <span className="mono">{selectedFriend.uid}</span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>身份角色</span>
                <span>{roleLabel(friendProfile?.role || selectedFriend.role)}</span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>注册时间</span>
                <span>
                  {loadingFriendProfile
                    ? '加载中...'
                    : friendProfile?.created_at
                      ? new Date(friendProfile.created_at).toLocaleString()
                      : '未知'}
                </span>
              </div>
              <div style={{ display: 'flex', justifyContent: 'space-between', fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>关系状态</span>
                <span style={{ color: 'var(--success)' }}>已是好友</span>
              </div>
            </div>

            <div style={{ marginTop: 18, display: 'flex', gap: 10 }}>
              <button
                type="button"
                className="btn-primary"
                onClick={() =>
                  selectedFriend.room_id
                    ? onOpenRoom(selectedFriend.room_id)
                    : void handleStartDm(selectedFriend.uid)
                }
              >
                <MessageSquare size={16} /> 发消息
              </button>
            </div>
          </div>
        )}

        {section === 'group_detail' && selectedGroup && (
          <div className="contacts-card">
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 12,
                marginBottom: 16,
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
                <Avatar
                  name={selectedGroup.title}
                  src={api.resolveUrl(selectedGroup.avatar_url)}
                  size={52}
                />
                <div>
                  <div style={{ fontSize: 18, fontWeight: 700 }}>{selectedGroup.title}</div>
                  <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                    {selectedGroup.id} · 共 {groupMembers.length} 名成员
                  </div>
                </div>
              </div>
              <button
                type="button"
                className="btn-primary"
                style={{ width: 'auto', padding: '0 16px', height: 38 }}
                onClick={() => onOpenRoom(selectedGroup.id)}
              >
                <MessageSquare size={15} /> 进入群聊
              </button>
            </div>

            {/* 群成员列表 */}
            <div className="history-title">群成员列表</div>
            {loadingGroupMembers ? (
              <div className="field-hint">正在加载群成员...</div>
            ) : (
              groupMembers.map((m) => (
                <div key={m.uid} className="list-card">
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                    <Avatar name={m.nickname} src={api.resolveUrl(m.avatar_url)} size={34} />
                    <div>
                      <div style={{ fontWeight: 600 }}>
                        {m.nickname}
                        <span
                          style={{
                            marginLeft: 6,
                            fontSize: 11,
                            color: m.role === 'owner' ? 'var(--brand)' : 'var(--text-muted)',
                          }}
                        >
                          [{roleLabel(m.role === 'owner' ? 'owner' : m.user_role === 'bot' ? 'bot' : m.role)}]
                        </span>
                      </div>
                      <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                        UID: {m.uid}
                      </div>
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 6 }}>
                    {m.uid !== myUid && (
                      <button
                        type="button"
                        className="btn-secondary"
                        style={{ height: 30, padding: '0 10px', fontSize: 12 }}
                        onClick={() => void handleStartDm(m.uid)}
                      >
                        私聊
                      </button>
                    )}
                    {(myGroupRole === 'owner' || myGroupRole === 'admin') &&
                      m.uid !== myUid &&
                      m.role !== 'owner' && (
                        <button
                          type="button"
                          className="btn-danger"
                          style={{ height: 30, padding: '0 10px', fontSize: 12 }}
                          onClick={() => void handleRemoveOrLeaveGroup(m.uid)}
                        >
                          <UserMinus size={13} /> 移出
                        </button>
                      )}
                  </div>
                </div>
              ))
            )}

            {/* 添加新成员 */}
            <div style={{ marginTop: 18, paddingTop: 14, borderTop: '1px solid var(--border)' }}>
              <div className="history-title">添加成员进群</div>
              <div style={{ display: 'flex', gap: 8, marginBottom: 10 }}>
                <input
                  className="input mono"
                  placeholder="输入成员 UID（如 10002 或 90001）"
                  value={addMemberUidInput}
                  onChange={(e) => setAddMemberUidInput(e.target.value)}
                />
                <button
                  type="button"
                  className="btn-secondary"
                  onClick={() => void handleAddGroupMembers()}
                >
                  <Plus size={14} /> 添加
                </button>
              </div>

              {invitableFriends.length > 0 && (
                <div style={{ marginBottom: 10 }}>
                  <div className="field-hint" style={{ marginBottom: 6 }}>
                    或直接勾选未入群的好友：
                  </div>
                  {invitableFriends.map((f) => (
                    <label key={f.uid} className="list-card" style={{ cursor: 'pointer' }}>
                      <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                        <input
                          type="checkbox"
                          checked={selectedAddUids.includes(f.uid)}
                          onChange={() => toggleSelectAddUid(f.uid)}
                        />
                        <Avatar name={f.nickname} src={api.resolveUrl(f.avatar_url)} size={30} />
                        <span>
                          {f.nickname}{' '}
                          <span className="mono" style={{ opacity: 0.7 }}>
                            #{f.uid}
                          </span>
                        </span>
                      </div>
                    </label>
                  ))}
                  {selectedAddUids.length > 0 && (
                    <button
                      type="button"
                      className="btn-primary"
                      onClick={() => void handleAddGroupMembers()}
                    >
                      <Plus size={15} /> 邀请已选的 {selectedAddUids.length} 位好友进群
                    </button>
                  )}
                </div>
              )}

              {myGroupRole !== 'owner' && (
                <div style={{ marginTop: 14, display: 'flex', justifyContent: 'flex-end' }}>
                  <button
                    type="button"
                    className="btn-danger"
                    onClick={() => void handleRemoveOrLeaveGroup(myUid)}
                  >
                    <LogOut size={14} /> 退出该群聊
                  </button>
                </div>
              )}
            </div>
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
                  <div className="field-hint">当前暂无好友可选，也可以先直接建群后再添加成员。</div>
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
