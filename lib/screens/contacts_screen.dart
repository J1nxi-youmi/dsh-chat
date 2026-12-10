import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/user_avatar.dart';

/// 加好友：按 UID 精确搜索，命中后直接发申请。
Future<void> openAddFriendDialog(
  BuildContext context,
  QingyuBackend backend,
) async {
  final controller = TextEditingController();
  UserProfile? found;
  String? error;
  bool busy = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('添加好友'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '对方 UID',
                hintText: '例如 10001',
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            if (error != null)
              Text(
                error!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(ctx).colorScheme.error,
                ),
              ),
            if (found != null && busy)
              Row(
                children: [
                  QingyuAvatar(
                    imageUrl: backend.resolveMediaUrl(found!.avatarUrl),
                    size: 36,
                  ),
                  const SizedBox(width: 10),
                  Text('${found!.displayName}（${found!.uid}）'),
                ],
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          if (found != null)
            FilledButton(
              onPressed: () async {
                try {
                  await backend.sendFriendRequest(int.parse(found!.uid));
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('好友申请已发送')),
                    );
                  }
                } catch (e) {
                  setLocal(() => error = e.toString().replaceFirst('Exception: ', ''));
                }
              },
              child: const Text('发送申请'),
            )
          else
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final uid = int.tryParse(controller.text.trim());
                      if (uid == null || uid <= 0) {
                        setLocal(() => error = '填一个有效的 UID');
                        return;
                      }
                      setLocal(() {
                        busy = true;
                        error = null;
                      });
                      try {
                        final user = await backend.searchUser(uid);
                        setLocal(() {
                          found = user;
                          busy = false;
                          error = user == null ? '没找到这个 UID' : null;
                        });
                      } catch (e) {
                        setLocal(() {
                          busy = false;
                          error = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: const Text('搜索'),
            ),
        ],
      ),
    ),
  );
  controller.dispose();
}

/// 一键发起群聊：先拉好友列表，再弹建群对话框。
Future<String?> openCreateGroupFlow(
  BuildContext context,
  QingyuBackend backend,
) async {
  List<UserProfile> friends = const <UserProfile>[];
  try {
    friends = (await backend.fetchFriends()).friends;
  } catch (_) {}
  if (!context.mounted) return null;
  return openCreateGroupDialog(context, backend, friends);
}

/// 新建群聊：起个名字，勾几个好友，创建后进群。
Future<String?> openCreateGroupDialog(
  BuildContext context,
  QingyuBackend backend,
  List<UserProfile> friends,
) async {
  final titleCtrl = TextEditingController();
  final selected = <int>{};
  String? error;

  final roomId = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('发起群聊'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                  labelText: '群名称',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: friends.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('暂无好友可选，可先建群后再拉人。'),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: friends.length,
                        itemBuilder: (_, i) {
                          final f = friends[i];
                          final uid = int.tryParse(f.uid) ?? 0;
                          final checked = selected.contains(uid);
                          return CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: checked,
                            title: Text(f.displayName),
                            subtitle: Text('UID: ${f.uid}'),
                            onChanged: (v) => setLocal(() {
                              if (v == true) {
                                selected.add(uid);
                              } else {
                                selected.remove(uid);
                              }
                            }),
                          );
                        },
                      ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ),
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
              final title = titleCtrl.text.trim();
              if (title.isEmpty) {
                setLocal(() => error = '群名称不能空着');
                return;
              }
              try {
                final id = await backend.createGroup(
                  title: title,
                  memberUids: selected.toList(),
                );
                if (ctx.mounted) Navigator.of(ctx).pop(id);
              } catch (e) {
                setLocal(() => error = e.toString().replaceFirst('Exception: ', ''));
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    ),
  );
  titleCtrl.dispose();
  return roomId;
}

/// 联系人页：常驻搜索 + 新的朋友 / 群通知 + 好友 | 群聊 | 机器人 三 Tab 平铺单行列表。
class ContactsView extends StatefulWidget {
  const ContactsView({
    super.key,
    required this.backend,
    required this.groups,
    required this.bots,
    required this.onOpenRoom,
    required this.onRefreshNeeded,
    required this.onPendingCountChanged,
  });

  final QingyuBackend backend;
  final List<Conversation> groups;
  final List<Conversation> bots;
  final Future<void> Function(String roomId) onOpenRoom;
  final Future<void> Function() onRefreshNeeded;
  final ValueChanged<int> onPendingCountChanged;

  @override
  State<ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<ContactsView> {
  FriendsOverview _overview = const FriendsOverview();
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  int _tab = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadFriends();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadFriends() async {
    try {
      final data = await widget.backend.fetchFriends();
      if (!mounted) return;
      setState(() {
        _overview = data;
        _loading = false;
        _error = null;
      });
      widget.onPendingCountChanged(data.incomingRequests.length);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  List<UserProfile> get _friends {
    final q = _query.trim().toLowerCase();
    return _overview.friends.where((f) {
      if (f.role == 'bot') return false;
      if (q.isEmpty) return true;
      return f.displayName.toLowerCase().contains(q) || f.uid.contains(q);
    }).toList();
  }

  List<Conversation> get _botRooms {
    final q = _query.trim().toLowerCase();
    return widget.bots.where((c) {
      if (q.isEmpty) return true;
      return c.title.toLowerCase().contains(q) ||
          (c.peerUid?.toString().contains(q) ?? false);
    }).toList();
  }

  List<Conversation> get _groups {
    final q = _query.trim().toLowerCase();
    return widget.groups.where((g) {
      if (q.isEmpty) return true;
      return g.title.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: QingyuSearchField(
            controller: _searchController,
            hintText: '搜索好友、群聊或机器人',
            onChanged: (v) => setState(() => _query = v),
            trailing: _query.isEmpty
                ? null
                : IconButton(
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
        ),
        _quickEntries(context),
        _tabs(context),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? EmptyHint(text: _error!, icon: Icons.error_outline_rounded)
                  : RefreshIndicator(
                      onRefresh: _loadFriends,
                      child: _list(context),
                    ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Text(
                '联系人',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: Haiwu.textPrimary(context),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '加好友',
                onPressed: () async {
                  await openAddFriendDialog(context, widget.backend);
                  await _loadFriends();
                },
                icon: Icon(
                  Icons.person_add_alt_1_rounded,
                  size: 21,
                  color: Haiwu.textSecondary(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quickEntries(BuildContext context) {
    final pending = _overview.incomingRequests.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          _quickRow(
            context,
            icon: Icons.person_search_outlined,
            title: '搜索 UID 加好友',
            badge: 0,
            onTap: () async {
              await openAddFriendDialog(context, widget.backend);
              await _loadFriends();
            },
          ),
          Container(height: 0.5, color: Haiwu.divider(context)),
          _quickRow(
            context,
            icon: Icons.group_add_outlined,
            title: '新建群聊',
            badge: 0,
            onTap: () async {
              final roomId = await openCreateGroupFlow(context, widget.backend);
              if (roomId != null && roomId.isNotEmpty) {
                await widget.onRefreshNeeded();
                await widget.onOpenRoom(roomId);
              }
            },
          ),
          Container(height: 0.5, color: Haiwu.divider(context)),
          _quickRow(
            context,
            icon: Icons.person_add_alt_rounded,
            title: '新的朋友',
            badge: pending,
            onTap: _openFriendRequests,
          ),
          Container(height: 0.5, color: Haiwu.divider(context)),
          _quickRow(
            context,
            icon: Icons.groups_2_outlined,
            title: '群通知',
            badge: 0,
            onTap: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('暂无新的群通知')),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _quickRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    required int badge,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Haiwu.brand.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: Haiwu.accent(context)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    color: Haiwu.textPrimary(context),
                  ),
                ),
              ),
              if (badge > 0) UnreadBadge(count: badge),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Haiwu.textSecondary(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabs(BuildContext context) {
    const labels = <String>['好友', '群聊', '机器人'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _tab = i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            _tab == i ? FontWeight.w700 : FontWeight.w400,
                        color: _tab == i
                            ? Haiwu.accent(context)
                            : Haiwu.textSecondary(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: 18,
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: _tab == i
                            ? Haiwu.accent(context)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context) {
    final children = <Widget>[];
    if (_tab == 0) {
      final friends = _friends;
      if (friends.isEmpty) {
        return ListView(
          children: const [
            SizedBox(height: 120),
            EmptyHint(
              icon: Icons.person_search_outlined,
              text: '还没有好友，点右上角加好友',
            ),
          ],
        );
      }
      for (final f in friends) {
        children.add(_friendRow(context, f));
      }
    } else if (_tab == 1) {
      final groups = _groups;
      children.add(_newGroupRow(context));
      for (final g in groups) {
        children.add(_groupRow(context, g));
      }
      if (groups.isEmpty) {
        children.add(const Padding(
          padding: EdgeInsets.only(top: 60),
          child: EmptyHint(icon: Icons.groups_outlined, text: '还没有群聊'),
        ));
      }
    } else {
      final bots = _botRooms;
      if (bots.isEmpty) {
        return ListView(
          children: const [
            SizedBox(height: 120),
            EmptyHint(
              icon: Icons.smart_toy_outlined,
              text: '还没有机器人会话',
            ),
          ],
        );
      }
      for (final b in bots) {
        children.add(_botRow(context, b));
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 110),
      children: [
        Container(
          decoration: BoxDecoration(
            color: Haiwu.surface(context),
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }

  Widget _botRow(BuildContext context, Conversation bot) {
    return InkWell(
      onTap: () => widget.onOpenRoom(bot.id),
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  QingyuAvatar(
                    imageUrl: widget.backend.resolveMediaUrl(bot.avatarUrl),
                    size: 36,
                  ),
                  const Positioned(
                    right: 0,
                    bottom: 0,
                    child: OnlineDot(online: true),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  bot.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    color: Haiwu.textPrimary(context),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const BotBadge(dense: true),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _friendRow(BuildContext context, UserProfile f) {
    return InkWell(
      onTap: () => _openFriendProfile(f),
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  QingyuAvatar(
                    imageUrl: widget.backend.resolveMediaUrl(f.avatarUrl),
                    size: 36,
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: OnlineDot(online: f.role == 'bot'),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Text(
                f.displayName,
                style: TextStyle(
                  fontSize: 15,
                  color: Haiwu.textPrimary(context),
                ),
              ),
              if (f.role == 'bot') ...[
                const SizedBox(width: 6),
                const BotBadge(dense: true),
              ],
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _newGroupRow(BuildContext context) {
    return InkWell(
      onTap: () async {
        final roomId = await openCreateGroupFlow(context, widget.backend);
        if (roomId != null && roomId.isNotEmpty) {
          await widget.onRefreshNeeded();
          await widget.onOpenRoom(roomId);
        }
      },
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Haiwu.brand.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.group_add_outlined,
                    size: 20, color: Haiwu.accent(context)),
              ),
              const SizedBox(width: 12),
              Text(
                '新建群聊',
                style: TextStyle(
                  fontSize: 15,
                  color: Haiwu.textPrimary(context),
                ),
              ),
              const Spacer(),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: Haiwu.textSecondary(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _groupRow(BuildContext context, Conversation g) {
    return InkWell(
      onTap: () => _openGroupSheet(g),
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              QingyuAvatar(
                imageUrl: widget.backend.resolveMediaUrl(g.avatarUrl),
                size: 36,
                isGroup: true,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  g.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    color: Haiwu.textPrimary(context),
                  ),
                ),
              ),
              if (g.unreadCount > 0)
                UnreadBadge(count: g.unreadCount),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openFriendRequests() async {
    if (_overview.incomingRequests.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂时没有新的好友申请')),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: 380,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Text(
                      '新的朋友',
                      style: Theme.of(ctx)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Text(
                      '${_overview.incomingRequests.length} 条',
                      style: TextStyle(
                        fontSize: 12,
                        color: Haiwu.textSecondary(ctx),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _overview.incomingRequests.length,
                  separatorBuilder: (_, _) => const Divider(height: 0.5),
                  itemBuilder: (_, i) {
                    final req = _overview.incomingRequests[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: QingyuAvatar(
                        imageUrl:
                            widget.backend.resolveMediaUrl(req.avatarUrl),
                        size: 38,
                      ),
                      title: Text(req.nickname),
                      subtitle: Text(
                        req.note?.isNotEmpty == true
                            ? req.note!
                            : 'UID: ${req.requesterUid}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () async {
                              try {
                                await widget.backend
                                    .rejectFriendRequest(req.id);
                                await _loadFriends();
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              } catch (_) {}
                            },
                            child: const Text('拒绝'),
                          ),
                          const SizedBox(width: 4),
                          FilledButton(
                            onPressed: () async {
                              try {
                                await widget.backend
                                    .acceptFriendRequest(req.id);
                                await _loadFriends();
                                await widget.onRefreshNeeded();
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              } catch (_) {}
                            },
                            child: const Text('同意'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _leaveGroup(BuildContext sheetCtx, Conversation group) async {
    final myUid = int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出群聊'),
        content: const Text('退出后这个群会从你的列表里消失，聊天记录不再显示。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.backend.removeGroupMember(group.id, myUid);
      if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
      await widget.onRefreshNeeded();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已退出群聊')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _openFriendProfile(UserProfile friend) async {
    UserProfile detailed = friend;
    try {
      final fetched = await widget.backend.searchUser(
        int.tryParse(friend.uid) ?? 0,
      );
      if (fetched != null) detailed = fetched;
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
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
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                detailed.displayName,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (detailed.role == 'bot') ...[
                              const SizedBox(width: 6),
                              const BotBadge(),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        InkWell(
                          onTap: () async {
                            await Clipboard.setData(
                              ClipboardData(text: detailed.uid),
                            );
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(content: Text('UID 已复制')),
                              );
                            }
                          },
                          child: Text(
                            'UID: ${detailed.uid}',
                            style: TextStyle(
                              fontSize: 12,
                              color: Haiwu.textSecondary(ctx),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  try {
                    final roomId = await widget.backend.createDm(
                      int.tryParse(detailed.uid) ?? 0,
                    );
                    await widget.onOpenRoom(roomId);
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          e.toString().replaceFirst('Exception: ', ''),
                        ),
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                label: const Text('发消息'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openGroupSheet(Conversation group) async {
    List<RoomMember> members = const <RoomMember>[];
    bool loaded = false;
    final myUid = int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;
    final addCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          if (!loaded) {
            loaded = true;
            widget.backend.fetchRoomMembers(group.id).then((list) {
              if (ctx.mounted) setLocal(() => members = list);
            }).catchError((_) {});
          }
          var myRole = group.myRole;
          for (final m in members) {
            if (m.uid == myUid) myRole = m.role;
          }
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                20 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    group.title,
                    style: Theme.of(ctx)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${members.length} 位成员',
                    style: TextStyle(
                      fontSize: 12,
                      color: Haiwu.textSecondary(ctx),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: members.length,
                      itemBuilder: (_, i) {
                        final m = members[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: QingyuAvatar(
                            imageUrl:
                                widget.backend.resolveMediaUrl(m.avatarUrl),
                            size: 34,
                          ),
                          title: Text(m.nickname),
                          subtitle: Text(m.role),
                          trailing: (myRole == 'owner' || myRole == 'admin') &&
                                  m.uid != myUid &&
                                  m.role != 'owner'
                              ? TextButton(
                                  onPressed: () async {
                                    try {
                                      await widget.backend.removeGroupMember(
                                        group.id,
                                        m.uid,
                                      );
                                      final updated = await widget.backend
                                          .fetchRoomMembers(group.id);
                                      if (ctx.mounted) {
                                        setLocal(() => members = updated);
                                      }
                                    } catch (_) {}
                                  },
                                  child: const Text('移出'),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: addCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '输入 UID 拉人进群',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final uid = int.tryParse(addCtrl.text.trim());
                          if (uid == null || uid <= 0) return;
                          try {
                            final updated = await widget.backend
                                .addGroupMembers(group.id, <int>[uid]);
                            addCtrl.clear();
                            if (ctx.mounted) setLocal(() => members = updated);
                          } catch (_) {}
                        },
                        child: const Text('添加'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      widget.onOpenRoom(group.id);
                    },
                    icon: const Icon(Icons.forum_outlined, size: 18),
                    label: const Text('进入群聊'),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: () => _leaveGroup(ctx, group),
                    icon: Icon(
                      Icons.logout_rounded,
                      size: 18,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                    label: Text(
                      '退出群聊',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    addCtrl.dispose();
  }
}
