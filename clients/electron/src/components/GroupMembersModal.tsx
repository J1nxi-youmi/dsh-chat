import React, { useEffect, useState } from 'react';
import { LogOut, Plus, UserMinus, X } from 'lucide-react';
import { ApiError, QingyuApiClient } from '../services/api';
import type { FriendItem, RoomItem, RoomMemberItem } from '../types';
import { Avatar } from './Avatar';

interface GroupMembersModalProps {
  api: QingyuApiClient;
  room: RoomItem;
  myUid: number;
  onClose: () => void;
  onViewUser: (uid: number, name?: string, avatar?: string) => void;
  onLeftGroup: (roomId: string) => void;
  onNotify: (text: string) => void;
}

function memberRoleTag(m: RoomMemberItem): string {
  if (m.role === 'owner') return '群主';
  if (m.role === 'admin') return '管理员';
  if (m.user_role === 'bot') return 'Bot';
  return '成员';
}

export const GroupMembersModal: React.FC<GroupMembersModalProps> = ({
  api,
  room,
  myUid,
  onClose,
  onViewUser,
  onLeftGroup,
  onNotify,
}) => {
  const [members, setMembers] = useState<RoomMemberItem[]>([]);
  const [friends, setFriends] = useState<FriendItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [manualUid, setManualUid] = useState('');
  const [selectedUids, setSelectedUids] = useState<number[]>([]);

  const loadData = async () => {
    setLoading(true);
    try {
      const [mRes, fRes] = await Promise.all([api.getRoomMembers(room.id), api.getFriends()]);
      setMembers(mRes.items ?? []);
      setFriends(fRes.friends ?? []);
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '加载群成员失败');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    void loadData();
  }, [room.id]);

  const handleAddMembers = async () => {
    const uids = new Set<number>(selectedUids);
    if (manualUid.trim()) {
      const n = Number(manualUid.trim());
      if (!Number.isInteger(n) || n <= 0) {
        onNotify('请输入有效的数字 UID');
        return;
      }
      uids.add(n);
    }
    if (uids.size === 0) {
      onNotify('请选择好友或输入要添加的 UID');
      return;
    }

    try {
      const res = await api.addGroupMembers(room.id, Array.from(uids));
      setMembers(res.items ?? []);
      setSelectedUids([]);
      setManualUid('');
      onNotify(
        res.added_uids.length > 0
          ? `已添加 ${res.added_uids.length} 位成员进群`
          : '所选用户已在群中或不存在',
      );
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '添加群成员失败');
    }
  };

  const handleRemove = async (targetUid: number) => {
    try {
      await api.removeGroupMember(room.id, targetUid);
      if (targetUid === myUid) {
        onNotify(`已退出群聊「${room.title}」`);
        onLeftGroup(room.id);
        onClose();
      } else {
        onNotify(`已移出成员 #${targetUid}`);
        await loadData();
      }
    } catch (err) {
      onNotify(err instanceof ApiError ? err.message : '操作失败');
    }
  };

  const memberSet = new Set(members.map((m) => m.uid));
  const invitableFriends = friends.filter((f) => !memberSet.has(f.uid));
  const myRole = members.find((m) => m.uid === myUid)?.role || room.my_role;

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-box" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <h2 className="modal-title">
            {room.title} · 群成员（{members.length}）
          </h2>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="关闭">
            <X size={18} />
          </button>
        </div>

        <div className="modal-body">
          <div className="history-title">当前成员（点击可查看资料）</div>
          {loading ? (
            <div className="field-hint">正在加载...</div>
          ) : (
            members.map((m) => (
              <div key={m.uid} className="list-card">
                <button
                  type="button"
                  style={{ display: 'flex', alignItems: 'center', gap: 10, textAlign: 'left' }}
                  onClick={() => onViewUser(m.uid, m.nickname, m.avatar_url)}
                >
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
                        [{memberRoleTag(m)}]
                      </span>
                    </div>
                    <div className="mono" style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                      UID: {m.uid}
                    </div>
                  </div>
                </button>
                {(myRole === 'owner' || myRole === 'admin') &&
                  m.uid !== myUid &&
                  m.role !== 'owner' && (
                    <button
                      type="button"
                      className="btn-danger"
                      style={{ height: 30, padding: '0 10px', fontSize: 12 }}
                      onClick={() => void handleRemove(m.uid)}
                    >
                      <UserMinus size={13} /> 移出
                    </button>
                  )}
              </div>
            ))
          )}

          <div style={{ marginTop: 16, paddingTop: 14, borderTop: '1px solid var(--border)' }}>
            <div className="history-title">添加成员进群</div>
            <div style={{ display: 'flex', gap: 8, marginBottom: 10 }}>
              <input
                className="input mono"
                placeholder="输入成员 UID（如 10002 或 90001）"
                value={manualUid}
                onChange={(e) => setManualUid(e.target.value)}
              />
              <button type="button" className="btn-secondary" onClick={() => void handleAddMembers()}>
                <Plus size={14} /> 添加
              </button>
            </div>

            {invitableFriends.length > 0 && (
              <div>
                <div className="field-hint" style={{ marginBottom: 6 }}>
                  勾选未入群的好友：
                </div>
                {invitableFriends.map((f) => (
                  <label key={f.uid} className="list-card" style={{ cursor: 'pointer' }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <input
                        type="checkbox"
                        checked={selectedUids.includes(f.uid)}
                        onChange={() =>
                          setSelectedUids((prev) =>
                            prev.includes(f.uid)
                              ? prev.filter((id) => id !== f.uid)
                              : [...prev, f.uid],
                          )
                        }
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
                {selectedUids.length > 0 && (
                  <button
                    type="button"
                    className="btn-primary"
                    onClick={() => void handleAddMembers()}
                  >
                    <Plus size={15} /> 邀请已选的 {selectedUids.length} 位好友进群
                  </button>
                )}
              </div>
            )}
          </div>

          {myRole !== 'owner' && (
            <div style={{ marginTop: 16, display: 'flex', justifyContent: 'flex-end' }}>
              <button type="button" className="btn-danger" onClick={() => void handleRemove(myUid)}>
                <LogOut size={14} /> 退出群聊
              </button>
            </div>
          )}
        </div>
      </div>
    </div>
  );
};
