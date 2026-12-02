import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../widgets/user_avatar.dart';

/// 手机端联系人页面：好友申请、搜索 UID、我的群聊（含成员管理）、我的好友（含资料卡）。
class ContactsView extends StatefulWidget {
  const ContactsView({
    super.key,
    required this.backend,
    required this.groups,
    required this.onOpenRoom,
    required this.onRefreshNeeded,
    required this.onPendingCountChanged,
  });

  final QingyuBackend backend;
  final List<Conversation> groups;
  final ValueChanged<String> onOpenRoom;
  final Future<void> Function() onRefreshNeeded;
  final ValueChanged<int> onPendingCountChanged;

  @override
  State<ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<ContactsView> {
  FriendsOverview _overview = const FriendsOverview();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  Future<void> _loadFriends() async {
    setState(() => _loading = true);
    try {
      final data = await widget.backend.fetchFriends();
      if (!mounted) return;
      setState(() {
        _overview = data;
        _loading = false;
      });
      widget.onPendingCountChanged(data.incomingRequests.length);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openSearchDialog() async {
    final uidCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    UserProfile? found;
    bool searched = false;
    bool busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              title: const Text('按 UID 搜索用户'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: uidCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '数字 UID',
                              hintText: '如 10002 或 90001',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: busy
                              ? null
                              : () async {
                                  final uid = int.tryParse(uidCtrl.text.trim());
                                  if (uid == null || uid <= 0) {
                                    _toast('请输入有效的数字 UID');
                                    return;
                                  }
                                  setLocal(() {
                                    busy = true;
                                    searched = false;
                                  });
                                  try {
                                    final u =
                                        await widget.backend.searchUser(uid);
                                    setLocal(() {
                                      found = u;
                                      searched = true;
                                    });
                                  } catch (e) {
                                    _toast(e
                                        .toString()
                                        .replaceFirst('Exception: ', ''));
                                  } finally {
                                    setLocal(() => busy = false);
                                  }
                                },
                          child: const Text('搜索'),
                        ),
                      ],
                    ),
                    if (searched && found == null) ...[
                      const SizedBox(height: 14),
                      const Text('未找到该 UID 对应的用户。'),
                    ],
                    if (found != null) ...[
                      const SizedBox(height: 14),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: QingyuAvatar(
                          imageUrl:
                              widget.backend.resolveMediaUrl(found!.avatarUrl),
                          size: 42,
                        ),
                        title: Text(found!.displayName),
                        subtitle: Text('UID: ${found!.uid} · ${found!.role}'),
                      ),
                      if (found!.role != 'bot' &&
                          found!.friendshipStatus != 'accepted') ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: noteCtrl,
                          decoration: const InputDecoration(
                            labelText: '验证留言（可选）',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton.tonal(
                            onPressed: () async {
                              final targetUid = int.tryParse(found!.uid);
                              if (targetUid == null) return;
                              try {
                                final roomId =
                                    await widget.backend.createDm(targetUid);
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                await widget.onRefreshNeeded();
                                widget.onOpenRoom(roomId);
                              } catch (e) {
                                _toast(e
                                    .toString()
                                    .replaceFirst('Exception: ', ''));
                              }
                            },
                            child: const Text('发私聊'),
                          ),
                          if (found!.role != 'bot' &&
                              found!.friendshipStatus != 'accepted')
                            FilledButton(
                              onPressed: () async {
                                final targetUid = int.tryParse(found!.uid);
                                if (targetUid == null) return;
                                try {
                                  final roomId = await widget.backend
                                      .sendFriendRequest(targetUid,
                                          note: noteCtrl.text.trim());
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  if (roomId != null) {
                                    _toast('已成为好友并开启私聊');
                                    await widget.onRefreshNeeded();
                                    widget.onOpenRoom(roomId);
                                  } else {
                                    _toast('好友申请已发送');
                                  }
                                } catch (e) {
                                  _toast(e
                                      .toString()
                                      .replaceFirst('Exception: ', ''));
                                }
                              },
                              child: const Text('加好友'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        );
      },
    );
    uidCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openCreateGroupDialog() async {
    final titleCtrl = TextEditingController();
    final selected = <int>{};

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              title: const Text('新建群聊'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: '群聊名称',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_overview.friends.isEmpty)
                      const Text('暂无好友可选，可先建群后再拉人。')
                    else
                      ..._overview.friends.map((f) {
                        final uid = int.tryParse(f.uid) ?? 0;
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: selected.contains(uid),
                          title: Text(f.displayName),
                          subtitle: Text('UID: ${f.uid}'),
                          onChanged: (v) {
                            setLocal(() {
                              if (v == true) {
                                selected.add(uid);
                              } else {
                                selected.remove(uid);
                              }
                            });
                          },
                        );
                      }),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    if (titleCtrl.text.trim().isEmpty) {
                      _toast('请输入群聊名称');
                      return;
                    }
                    try {
                      final roomId = await widget.backend.createGroup(
                        title: titleCtrl.text.trim(),
                        memberUids: selected.toList(),
                      );
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await widget.onRefreshNeeded();
                      widget.onOpenRoom(roomId);
                    } catch (e) {
                      _toast(e.toString().replaceFirst('Exception: ', ''));
                    }
                  },
                  child: const Text('创建'),
                ),
              ],
            );
          },
        );
      },
    );
    titleCtrl.dispose();
  }

  Future<void> _showFriendProfileSheet(UserProfile friend) async {
    UserProfile detailed = friend;
    final uid = int.tryParse(friend.uid);
    if (uid != null) {
      try {
        final fetched = await widget.backend.searchUser(uid);
        if (fetched != null) detailed = fetched;
      } catch (_) {}
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    QingyuAvatar(
                      imageUrl:
                          widget.backend.resolveMediaUrl(detailed.avatarUrl),
                      size: 56,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            detailed.displayName,
                            style: Theme.of(ctx)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text('UID: ${detailed.uid} · ${detailed.role}'),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () async {
                    if (uid == null) return;
                    try {
                      final roomId = await widget.backend.createDm(uid);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      await widget.onRefreshNeeded();
                      widget.onOpenRoom(roomId);
                    } catch (e) {
                      _toast(e.toString().replaceFirst('Exception: ', ''));
                    }
                  },
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('发消息'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showGroupSheet(Conversation group) async {
    List<RoomMember> members = const <RoomMember>[];
    bool loading = true;
    final addUidCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            if (loading) {
              loading = false;
              widget.backend.fetchRoomMembers(group.id).then((list) {
                if (ctx.mounted) {
                  setLocal(() => members = list);
                }
              }).catchError((_) {});
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  8,
                  20,
                  20 + MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${group.title}（${members.length} 人）',
                            style: Theme.of(ctx)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            widget.onOpenRoom(group.id);
                          },
                          child: const Text('进入群聊'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: members.length,
                        itemBuilder: (_, idx) {
                          final m = members[idx];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: QingyuAvatar(
                              imageUrl:
                                  widget.backend.resolveMediaUrl(m.avatarUrl),
                              size: 34,
                            ),
                            title: Text('${m.nickname} (${m.role})'),
                            subtitle: Text('UID: ${m.uid}'),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: addUidCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: '输入 UID 拉人进群',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final uid = int.tryParse(addUidCtrl.text.trim());
                            if (uid == null || uid <= 0) {
                              _toast('请输入有效数字 UID');
                              return;
                            }
                            try {
                              final updated = await widget.backend
                                  .addGroupMembers(group.id, <int>[uid]);
                              addUidCtrl.clear();
                              setLocal(() => members = updated);
                              _toast('已尝试添加 UID $uid 进群');
                            } catch (e) {
                              _toast(e
                                  .toString()
                                  .replaceFirst('Exception: ', ''));
                            }
                          },
                          child: const Text('添加'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    addUidCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait(<Future<void>>[
          _loadFriends(),
          widget.onRefreshNeeded(),
        ]);
      },
      child: ListView(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: colors.primaryContainer,
              child: Icon(Icons.person_search, color: colors.onPrimaryContainer),
            ),
            title: const Text('搜索 UID 加好友'),
            subtitle: const Text('查找用户或 DSH Bot（90001）'),
            onTap: _openSearchDialog,
          ),
          ListTile(
            leading: CircleAvatar(
              backgroundColor: colors.secondaryContainer,
              child: Icon(Icons.group_add, color: colors.onSecondaryContainer),
            ),
            title: const Text('新建群聊'),
            subtitle: const Text('创建新的群聊房间'),
            onTap: _openCreateGroupDialog,
          ),
          if (_overview.incomingRequests.isNotEmpty) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                '新的朋友（${_overview.incomingRequests.length}）',
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: colors.primary),
              ),
            ),
            ..._overview.incomingRequests.map((req) {
              return ListTile(
                leading: QingyuAvatar(
                  imageUrl: widget.backend.resolveMediaUrl(req.avatarUrl),
                  size: 40,
                ),
                title: Text('${req.nickname} (#${req.requesterUid})'),
                subtitle: req.note == null || req.note!.isEmpty
                    ? null
                    : Text(req.note!),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    FilledButton.tonal(
                      onPressed: () async {
                        try {
                          final roomId = await widget.backend
                              .acceptFriendRequest(req.id);
                          await _loadFriends();
                          await widget.onRefreshNeeded();
                          if (roomId != null) widget.onOpenRoom(roomId);
                        } catch (e) {
                          _toast(e.toString().replaceFirst('Exception: ', ''));
                        }
                      },
                      child: const Text('同意'),
                    ),
                    TextButton(
                      onPressed: () async {
                        try {
                          await widget.backend.rejectFriendRequest(req.id);
                          await _loadFriends();
                        } catch (e) {
                          _toast(e.toString().replaceFirst('Exception: ', ''));
                        }
                      },
                      child: const Text('拒绝'),
                    ),
                  ],
                ),
              );
            }),
          ],
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              '我的群聊（${widget.groups.length}）',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
          if (widget.groups.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text('暂无群聊'),
            )
          else
            ...widget.groups.map((g) {
              return ListTile(
                leading: QingyuAvatar(
                  imageUrl: widget.backend.resolveMediaUrl(g.avatarUrl),
                  size: 40,
                  isGroup: true,
                ),
                title: Text(g.title),
                subtitle: Text(g.id),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showGroupSheet(g),
              );
            }),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              '我的好友（${_overview.friends.length}）',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
          if (_loading && _overview.friends.isEmpty)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_overview.friends.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text('暂无好友，点击上方「搜索 UID 加好友」添加联系人。'),
            )
          else
            ..._overview.friends.map((f) {
              return ListTile(
                leading: QingyuAvatar(
                  imageUrl: widget.backend.resolveMediaUrl(f.avatarUrl),
                  size: 40,
                ),
                title: Text(f.displayName),
                subtitle: Text('UID: ${f.uid}'),
                onTap: () => _showFriendProfileSheet(f),
              );
            }),
        ],
      ),
    );
  }
}
