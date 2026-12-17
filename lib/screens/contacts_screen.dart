import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/user_avatar.dart';
import 'group_detail_screen.dart';
import 'user_profile_screen.dart';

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
            if (found != null)
              Row(
                children: [
                  QingyuAvatar(
                    imageUrl: backend.resolveMediaUrl(found!.avatarUrl),
                    size: 36,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${found!.displayName}（${found!.uid}）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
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
                final isBot = found!.role == 'bot' ||
                    (int.tryParse(found!.uid) ?? 0) >= 90001;
                try {
                  await backend.sendFriendRequest(int.parse(found!.uid));
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(isBot ? '已添加机器人为好友' : '好友申请已发送'),
                      ),
                    );
                  }
                } catch (e) {
                  setLocal(() => error = e.toString().replaceFirst('Exception: ', ''));
                }
              },
              child: Text(
                (found!.role == 'bot' ||
                        (int.tryParse(found!.uid) ?? 0) >= 90001)
                    ? '添加机器人'
                    : '发送申请',
              ),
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

/// 联系人页：常驻搜索 + 快捷入口 + 好友 | 群聊 | 机器人 三 Tab 平铺单行列表。
class ContactsView extends StatefulWidget {
  const ContactsView({
    super.key,
    required this.backend,
    required this.groups,
    this.onOpenProfile,
    required this.onOpenRoom,
    required this.onRefreshNeeded,
    required this.onPendingCountChanged,
  });

  final QingyuBackend backend;
  final List<Conversation> groups;
  final VoidCallback? onOpenProfile;
  final Future<void> Function(String roomId) onOpenRoom;
  final Future<void> Function() onRefreshNeeded;
  final ValueChanged<int> onPendingCountChanged;

  @override
  State<ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<ContactsView> {
  FriendsOverview _overview = const FriendsOverview();
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey _addBtnKey = GlobalKey();
  String _query = '';
  int _tab = 0;
  bool _loading = true;
  String? _error;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);
  String get _myUid => widget.backend.currentSession?.uid ?? '';

  void _onRemarksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    HostLocalCache.remarksVersion.addListener(_onRemarksChanged);
    _loadFriends();
  }

  @override
  void dispose() {
    HostLocalCache.remarksVersion.removeListener(_onRemarksChanged);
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

  bool _isBotUser(UserProfile u) =>
      u.role == 'bot' || (int.tryParse(u.uid) ?? 0) >= 90001;

  String _friendDisplayName(UserProfile u) =>
      _cache.resolveUserDisplayName(_myUid, u.uid, u.displayName);

  String _groupDisplayName(Conversation g) =>
      _cache.resolveGroupDisplayName(_myUid, g.id, g.title);

  List<UserProfile> get _friends {
    final q = _query.trim().toLowerCase();
    return _overview.friends.where((f) {
      if (_isBotUser(f)) return false;
      if (q.isEmpty) return true;
      return _friendDisplayName(f).toLowerCase().contains(q) ||
          f.displayName.toLowerCase().contains(q) ||
          f.uid.contains(q);
    }).toList();
  }

  List<UserProfile> get _botFriends {
    final q = _query.trim().toLowerCase();
    return _overview.friends.where((f) {
      if (!_isBotUser(f)) return false;
      if (q.isEmpty) return true;
      return _friendDisplayName(f).toLowerCase().contains(q) ||
          f.displayName.toLowerCase().contains(q) ||
          f.uid.contains(q);
    }).toList();
  }

  List<Conversation> get _groups {
    final q = _query.trim().toLowerCase();
    return widget.groups.where((g) {
      if (q.isEmpty) return true;
      return _groupDisplayName(g).toLowerCase().contains(q) ||
          g.title.toLowerCase().contains(q);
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
    final session = widget.backend.currentSession;
    final profile = widget.backend.currentProfile;
    final avatarUrl = widget.backend.resolveMediaUrl(
      profile?.avatarUrl ?? session?.avatarUrl,
    );
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
          child: Row(
            children: [
              GestureDetector(
                onTap: widget.onOpenProfile,
                child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
              ),
              const SizedBox(width: 10),
              Text(
                '联系人',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Haiwu.textPrimary(context),
                ),
              ),
              const Spacer(),
              IconButton(
                key: _addBtnKey,
                tooltip: '发起群聊或添加朋友',
                onPressed: _openCreateMenu,
                icon: Icon(
                  Icons.add_rounded,
                  size: 26,
                  color: Haiwu.textPrimary(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openCreateMenu() async {
    await showAnchoredActionMenu(
      context: context,
      anchorKey: _addBtnKey,
      items: [
        AnchoredMenuItem(
          icon: Icons.chat_bubble_rounded,
          label: '发起群聊',
          onTap: () async {
            if (!mounted) return;
            final roomId = await openCreateGroupFlow(context, widget.backend);
            if (roomId != null && roomId.isNotEmpty) {
              await widget.onRefreshNeeded();
              await widget.onOpenRoom(roomId);
            }
          },
        ),
        AnchoredMenuItem(
          icon: Icons.person_add_alt_1_rounded,
          label: '添加朋友',
          onTap: () async {
            if (!mounted) return;
            await openAddFriendDialog(context, widget.backend);
            await _loadFriends();
            await widget.onRefreshNeeded();
          },
        ),
      ],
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
      child: _quickRow(
        context,
        icon: Icons.person_add_alt_rounded,
        title: '新的朋友',
        badge: pending,
        onTap: _openFriendRequests,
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
      if (groups.isEmpty) {
        return ListView(
          children: const [
            SizedBox(height: 120),
            EmptyHint(
              icon: Icons.groups_outlined,
              text: '还没有群聊，点右上角 + 新建群聊',
            ),
          ],
        );
      }
      for (final g in groups) {
        children.add(_groupRow(context, g));
      }
    } else {
      final bots = _botFriends;
      if (bots.isEmpty) {
        return ListView(
          children: const [
            SizedBox(height: 120),
            EmptyHint(
              icon: Icons.smart_toy_outlined,
              text: '还没有添加机器人，可通过「搜索 UID 加好友」手动添加',
            ),
          ],
        );
      }
      for (final b in bots) {
        children.add(_friendRow(context, b));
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
              Flexible(
                child: Text(
                  _friendDisplayName(f),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    color: Haiwu.textPrimary(context),
                  ),
                ),
              ),
              if (f.role == 'bot') ...[
                const SizedBox(width: 6),
                const BotBadge(dense: true),
              ],
              const SizedBox(width: 8),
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
                  _groupDisplayName(g),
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

  Future<void> _openFriendProfile(UserProfile friend) async {
    final uid = int.tryParse(friend.uid) ?? 0;
    if (uid <= 0) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          backend: widget.backend,
          uid: uid,
          initialUser: friend,
          onOpenRoom: widget.onOpenRoom,
          onFriendChanged: () async {
            await _loadFriends();
            await widget.onRefreshNeeded();
          },
        ),
      ),
    );
    await _loadFriends();
  }

  Future<void> _openGroupSheet(Conversation group) async {
    await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(
        builder: (_) => GroupDetailScreen(
          backend: widget.backend,
          conversation: group,
          onOpenRoom: widget.onOpenRoom,
          onRefreshNeeded: () async {
            await widget.onRefreshNeeded();
            await _loadFriends();
          },
        ),
      ),
    );
    await widget.onRefreshNeeded();
  }
}
