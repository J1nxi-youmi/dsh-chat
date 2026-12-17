import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/user_avatar.dart';
import 'chat_screen.dart';
import 'contacts_screen.dart';
import 'settings_screen.dart';

/// 响应式主界面：宽屏（桌面端）双栏布局，窄屏（移动端）三 Tab + 悬浮胶囊导航。
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.backend,
    required this.appVersion,
    required this.themeController,
    required this.onSwitchServer,
    required this.onLogout,
    required this.onPasswordChanged,
  });

  final QingyuBackend backend;
  final String appVersion;
  final ThemeModeController themeController;
  final VoidCallback onSwitchServer;
  final Future<void> Function() onLogout;
  final Future<void> Function() onPasswordChanged;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  StreamSubscription<void>? _subscription;
  List<Conversation> _conversations = const <Conversation>[];
  Set<String> _hiddenRoomIds = <String>{};
  final Map<String, int> _lastKnownSeq = <String, int>{};
  final TextEditingController _roomSearchController = TextEditingController();
  final GlobalKey _addBtnKey = GlobalKey();
  String _roomQuery = '';
  String? _selectedId;
  int _tabIndex = 0;
  int _pendingFriendCount = 0;
  bool _loading = true;
  String? _errorText;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);
  String get _currentUid =>
      widget.backend.currentSession?.uid ??
      widget.backend.currentProfile?.uid ??
      '';

  String _convDisplayTitle(Conversation conv) {
    if (_currentUid.isEmpty) return conv.title;
    if (conv.type == ConversationType.group) {
      return _cache.resolveGroupDisplayName(_currentUid, conv.id, conv.title);
    }
    if (conv.peerUid != null) {
      return _cache.resolveUserDisplayName(
        _currentUid,
        '${conv.peerUid}',
        conv.title,
      );
    }
    return conv.title;
  }

  void _onRemarksChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    HostLocalCache.remarksVersion.addListener(_onRemarksChanged);
    // 首帧同步命中内存缓存（main 已预热磁盘会话列表），冷启动零转圈秒出消息列表。
    if (_currentUid.isNotEmpty) {
      final cached = _cache.getMemoryConversations(_currentUid);
      if (cached != null && cached.isNotEmpty) {
        _conversations = cached;
        _loading = false;
        _selectedId = cached.first.id;
        for (final item in cached) {
          _lastKnownSeq[item.id] = item.lastSeq;
        }
      }
    }
    _loadInitial();
    _subscription = widget.backend.updates.listen((_) {
      _loadConversations(silent: true);
    });
  }

  Future<void> _loadInitial() async {
    _hiddenRoomIds = await _cache.loadHiddenRooms();
    if (_currentUid.isNotEmpty) {
      await _cache.loadRemarks(_currentUid);
    }
    // 如果首帧未命中内存缓存（例如刚完成登录或切换账号），立即兜底读一次磁盘缓存。
    if (_conversations.isEmpty && _currentUid.isNotEmpty) {
      final disk = await _cache.loadCachedConversations(_currentUid);
      if (mounted && disk.isNotEmpty) {
        final visible =
            disk.where((c) => !_hiddenRoomIds.contains(c.id)).toList();
        setState(() {
          _conversations = disk;
          _loading = false;
          _errorText = null;
          _selectedId = visible.isNotEmpty ? visible.first.id : null;
        });
        for (final item in disk) {
          _lastKnownSeq[item.id] = item.lastSeq;
        }
      }
    } else if (mounted && _hiddenRoomIds.isNotEmpty) {
      setState(() {});
    }

    // 并行静默拉取资料、最新会话与好友待审批数，绝不阻塞会话列表首屏显示。
    unawaited(_refreshProfileSilently());
    unawaited(_loadConversations(silent: _conversations.isNotEmpty));
    unawaited(_refreshPendingFriendsSilently());
  }

  Future<void> _refreshProfileSilently() async {
    try {
      await widget.backend.fetchProfile();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _refreshPendingFriendsSilently() async {
    try {
      final friends = await widget.backend.fetchFriends();
      if (mounted) {
        setState(() => _pendingFriendCount = friends.incomingRequests.length);
      }
    } catch (_) {}
  }

  Future<void> _openRoomById(String roomId) async {
    if (_hiddenRoomIds.remove(roomId)) {
      await _cache.saveHiddenRooms(_hiddenRoomIds);
    }
    await _loadConversations(silent: true);
    if (!mounted) return;
    Conversation? target;
    for (final c in _conversations) {
      if (c.id == roomId) {
        target = c;
        break;
      }
    }
    setState(() {
      _tabIndex = 0;
      _selectedId = roomId;
    });
    if (target != null && MediaQuery.sizeOf(context).width < 760) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            backend: widget.backend,
            conversation: target!,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    HostLocalCache.remarksVersion.removeListener(_onRemarksChanged);
    _subscription?.cancel();
    _roomSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({bool silent = false}) async {
    if (!silent && _conversations.isEmpty) {
      setState(() {
        _loading = true;
        _errorText = null;
      });
    }
    try {
      final list = await widget.backend.fetchConversations();
      if (!mounted) return;
      bool hiddenChanged = false;
      for (final item in list) {
        final prevSeq = _lastKnownSeq[item.id];
        if (prevSeq != null &&
            item.lastSeq > prevSeq &&
            _hiddenRoomIds.remove(item.id)) {
          hiddenChanged = true;
        }
        _lastKnownSeq[item.id] = item.lastSeq;
      }
      if (hiddenChanged) {
        unawaited(_cache.saveHiddenRooms(_hiddenRoomIds));
      }
      if (_currentUid.isNotEmpty) {
        unawaited(_cache.saveCachedConversations(_currentUid, list));
      }
      final visible = list.where((c) => !_hiddenRoomIds.contains(c.id)).toList();
      setState(() {
        _conversations = list;
        _loading = false;
        _errorText = null;
        if (_selectedId == null ||
            !visible.any((item) => item.id == _selectedId)) {
          _selectedId = visible.isNotEmpty ? visible.first.id : null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // 已有本地缓存时静默保留缓存内容，不用报错页覆盖列表
        if (_conversations.isEmpty) {
          _errorText = e.toString().replaceFirst('Exception: ', '');
        }
        _loading = false;
      });
    }
  }

  Future<void> _openProfile() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => ProfileDialog(backend: widget.backend),
    );
    if (updated == true && mounted) setState(() {});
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
            List<UserProfile> friends = const <UserProfile>[];
            try {
              friends = (await widget.backend.fetchFriends()).friends;
            } catch (_) {}
            if (!mounted) return;
            final roomId = await openCreateGroupDialog(
              context,
              widget.backend,
              friends,
            );
            if (roomId != null && roomId.isNotEmpty) {
              await _openRoomById(roomId);
            }
          },
        ),
        AnchoredMenuItem(
          icon: Icons.person_add_alt_1_rounded,
          label: '添加朋友',
          onTap: () async {
            if (!mounted) return;
            await openAddFriendDialog(context, widget.backend);
            await _loadConversations(silent: true);
          },
        ),
      ],
    );
  }

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    String two(int v) => v.toString().padLeft(2, '0');
    if (sameDay) return '${two(local.hour)}:${two(local.minute)}';
    final yesterday = now.subtract(const Duration(days: 1));
    if (local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day) {
      return '昨天';
    }
    return '${local.month}/${local.day}';
  }

  Conversation? get _selectedConversation {
    if (_selectedId == null) return null;
    for (final conv in _conversations) {
      if (conv.id == _selectedId) return conv;
    }
    return null;
  }

  List<Conversation> get _visibleConversations => _conversations
      .where((c) => !_hiddenRoomIds.contains(c.id))
      .where((c) {
        final q = _roomQuery.trim().toLowerCase();
        if (q.isEmpty) return true;
        final display = _convDisplayTitle(c).toLowerCase();
        return display.contains(q) || c.title.toLowerCase().contains(q);
      })
      .toList();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 760;
        if (!isDesktop) {
          return Scaffold(
            backgroundColor: Haiwu.canvas(context),
            extendBody: true,
            body: IndexedStack(
              index: _tabIndex,
              children: [
                _buildMessagesPage(context),
                ContactsView(
                  backend: widget.backend,
                  groups: _conversations
                      .where((c) => c.type == ConversationType.group)
                      .toList(),
                  onOpenProfile: _openProfile,
                  onOpenRoom: (roomId) => _openRoomById(roomId),
                  onRefreshNeeded: () => _loadConversations(silent: true),
                  onPendingCountChanged: (count) {
                    if (mounted && count != _pendingFriendCount) {
                      setState(() => _pendingFriendCount = count);
                    }
                  },
                ),
                MyView(
                  backend: widget.backend,
                  appVersion: widget.appVersion,
                  themeController: widget.themeController,
                  onSwitchServer: widget.onSwitchServer,
                  onLogout: widget.onLogout,
                  onPasswordChanged: widget.onPasswordChanged,
                ),
              ],
            ),
            bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.fromLTRB(28, 0, 28, 8),
              child: CapsuleTabBar(
                index: _tabIndex,
                onChanged: (i) => setState(() => _tabIndex = i),
                unreadCount: _totalUnread,
                contactBadgeCount: _pendingFriendCount,
              ),
            ),
          );
        }

        final selected = _selectedConversation;
        return Scaffold(
          backgroundColor: Haiwu.canvas(context),
          body: Row(
            children: [
              SizedBox(
                width: 320,
                child: Container(
                  color: Haiwu.surface(context),
                  child: _buildMessagesPage(context),
                ),
              ),
              Container(width: 0.5, color: Haiwu.divider(context)),
              Expanded(
                child: selected == null
                    ? const EmptyHint(
                        icon: Icons.chat_bubble_outline_rounded,
                        text: '选一个会话开始聊天',
                      )
                    : ChatPane(
                        key: ValueKey<String>(selected.id),
                        backend: widget.backend,
                        conversation: selected,
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  int get _totalUnread =>
      _conversations.fold<int>(0, (sum, c) => sum + c.unreadCount);

  Widget _buildMessagesPage(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
          child: QingyuSearchField(
            controller: _roomSearchController,
            hintText: '搜索会话或联系人',
            onChanged: (v) => setState(() => _roomQuery = v),
            trailing: _roomQuery.isEmpty
                ? null
                : IconButton(
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: () {
                      _roomSearchController.clear();
                      setState(() => _roomQuery = '');
                    },
                  ),
          ),
        ),
        Expanded(child: _buildConversationList(context)),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final session = widget.backend.currentSession;
    final profile = widget.backend.currentProfile;
    final avatarUrl = widget.backend.resolveMediaUrl(
      profile?.avatarUrl ?? session?.avatarUrl,
    );
    final displayName =
        profile?.displayName ?? session?.displayName ?? '青屿 IM';
    final serverName = widget.backend.serverInfo.name;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 58,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
          child: Row(
            children: [
              GestureDetector(
                onTap: _openProfile,
                child: QingyuAvatar(imageUrl: avatarUrl, size: 38),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _openProfile,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          height: 1.15,
                          color: Haiwu.textPrimary(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Haiwu.online,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '在线 · $serverName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Haiwu.textSecondary(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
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

  Future<void> _showRoomMenu(Conversation conv) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (conv.unreadCount > 0)
              ListTile(
                leading: const Icon(Icons.mark_chat_read_outlined),
                title: const Text('标记为已读'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await widget.backend.markRoomRead(
                    conversationId: conv.id,
                    readSeq: conv.lastSeq,
                  );
                  await _loadConversations(silent: true);
                },
              ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(ctx).colorScheme.error,
              ),
              title: Text(
                '删除会话（仅本机隐藏）',
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                setState(() {
                  _hiddenRoomIds.add(conv.id);
                  if (_selectedId == conv.id) _selectedId = null;
                });
                await _cache.saveHiddenRooms(_hiddenRoomIds);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('已删除会话「${conv.title}」（有新消息时自动恢复）'),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _buildConversationList(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorText != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 36,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 10),
              Text(_errorText!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: _loadConversations,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final visible = _visibleConversations;
    if (visible.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 120),
          EmptyHint(
            icon: Icons.forum_outlined,
            text: _roomQuery.isEmpty ? '还没有会话' : '没有匹配的会话',
          ),
        ],
      );
    }

    final isDesktop = MediaQuery.sizeOf(context).width >= 760;
    if (isDesktop) {
      return RefreshIndicator(
        onRefresh: _loadConversations,
        child: ListView.separated(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: visible.length,
          separatorBuilder: (_, _) => Padding(
            padding: const EdgeInsets.only(left: 76),
            child: Container(height: 0.5, color: Haiwu.divider(context)),
          ),
          itemBuilder: (context, index) =>
              _conversationRow(context, visible[index], index == 0),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadConversations,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 110),
        children: [
          Container(
            decoration: BoxDecoration(
              color: Haiwu.surface(context),
              borderRadius: BorderRadius.circular(16),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 74),
                      child: Container(
                        height: 0.5,
                        color: Haiwu.divider(context),
                      ),
                    ),
                  _conversationRow(context, visible[i], i == 0),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _conversationRow(
    BuildContext context,
    Conversation conv,
    bool first,
  ) {
    final isGroup = conv.type == ConversationType.group;
    final selected =
        MediaQuery.sizeOf(context).width >= 760 && conv.id == _selectedId;
    final isBot = !isGroup && (conv.peerUid ?? 0) >= 90001;
    final avatarUrl = widget.backend.resolveMediaUrl(conv.avatarUrl);

    return Material(
      color: selected
          ? Haiwu.brand.withValues(alpha: 0.07)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (MediaQuery.sizeOf(context).width >= 760) {
            setState(() => _selectedId = conv.id);
          } else {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(
                  backend: widget.backend,
                  conversation: conv,
                ),
              ),
            );
          }
        },
        onLongPress: () => _showRoomMenu(conv),
        child: SizedBox(
          height: 70,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    QingyuAvatar(
                      imageUrl: avatarUrl,
                      size: 48,
                      isGroup: isGroup,
                    ),
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: OnlineDot(online: isBot),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _convDisplayTitle(conv),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: conv.unreadCount > 0
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: Haiwu.textPrimary(context),
                                    ),
                                  ),
                                ),
                                if (isBot) ...[
                                  const SizedBox(width: 6),
                                  const BotBadge(dense: true),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(conv.lastMessageAt),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Haiwu.textSecondary(context),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              conv.lastMessagePreview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: Haiwu.textSecondary(context),
                              ),
                            ),
                          ),
                          if (conv.unreadCount > 0) ...[
                            const SizedBox(width: 8),
                            UnreadBadge(count: conv.unreadCount),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
