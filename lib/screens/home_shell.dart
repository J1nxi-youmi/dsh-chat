import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/user_avatar.dart';
import 'chat_screen.dart';
import 'contacts_screen.dart';
import 'settings_screen.dart';

/// 响应式主界面：宽屏（桌面端）双栏布局，窄屏（移动端）单栏会话列表 + 聊天页。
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
  String _roomQuery = '';
  String? _selectedId;
  int _mobileTabIndex = 0;
  int _pendingFriendCount = 0;
  bool _loading = true;
  String? _errorText;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  @override
  void initState() {
    super.initState();
    _loadInitial();
    _subscription = widget.backend.updates.listen((_) {
      _loadConversations(silent: true);
    });
  }

  Future<void> _loadInitial() async {
    _hiddenRoomIds = await _cache.loadHiddenRooms();
    try {
      await widget.backend.fetchProfile();
    } catch (_) {}
    await _loadConversations();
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
      _mobileTabIndex = 0;
      _selectedId = roomId;
    });
    if (target != null && MediaQuery.of(context).size.width < 760) {
      Navigator.of(context).push(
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
    _subscription?.cancel();
    _roomSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({bool silent = false}) async {
    if (!silent) {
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
      final visible = list.where((c) => !_hiddenRoomIds.contains(c.id)).toList();
      setState(() {
        _conversations = list;
        _loading = false;
        if (_selectedId == null ||
            !visible.any((item) => item.id == _selectedId)) {
          _selectedId = visible.isNotEmpty ? visible.first.id : null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _openProfile() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => ProfileDialog(backend: widget.backend),
    );
    if (updated == true && mounted) {
      setState(() {});
    }
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          backend: widget.backend,
          appVersion: widget.appVersion,
          themeController: widget.themeController,
          onSwitchServer: widget.onSwitchServer,
          onLogout: widget.onLogout,
          onPasswordChanged: widget.onPasswordChanged,
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Conversation? get _selectedConversation {
    if (_selectedId == null) return null;
    for (final conv in _conversations) {
      if (conv.id == _selectedId) return conv;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 760;
        if (!isDesktop) {
          final groups = _conversations
              .where((c) => c.type == ConversationType.group)
              .toList();
          final totalUnread = _conversations.fold<int>(
            0,
            (sum, c) => sum + c.unreadCount,
          );
          return Scaffold(
            appBar: _buildAppBar(context),
            body: _mobileTabIndex == 0
                ? _buildConversationList(isDesktop: false)
                : ContactsView(
                    backend: widget.backend,
                    groups: groups,
                    onOpenRoom: (roomId) => _openRoomById(roomId),
                    onRefreshNeeded: () => _loadConversations(silent: true),
                    onPendingCountChanged: (count) {
                      if (mounted) setState(() => _pendingFriendCount = count);
                    },
                  ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _mobileTabIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _mobileTabIndex = idx),
              destinations: <NavigationDestination>[
                NavigationDestination(
                  icon: totalUnread > 0
                      ? Badge(
                          label: Text('$totalUnread'),
                          child: const Icon(Icons.chat_bubble_outline),
                        )
                      : const Icon(Icons.chat_bubble_outline),
                  selectedIcon: totalUnread > 0
                      ? Badge(
                          label: Text('$totalUnread'),
                          child: const Icon(Icons.chat_bubble),
                        )
                      : const Icon(Icons.chat_bubble),
                  label: '消息',
                ),
                NavigationDestination(
                  icon: _pendingFriendCount > 0
                      ? Badge(
                          label: Text('$_pendingFriendCount'),
                          child: const Icon(Icons.contacts_outlined),
                        )
                      : const Icon(Icons.contacts_outlined),
                  selectedIcon: _pendingFriendCount > 0
                      ? Badge(
                          label: Text('$_pendingFriendCount'),
                          child: const Icon(Icons.contacts),
                        )
                      : const Icon(Icons.contacts),
                  label: '联系人',
                ),
              ],
            ),
          );
        }

        final selected = _selectedConversation;
        return Scaffold(
          body: Row(
            children: [
              SizedBox(
                width: 310,
                child: Column(
                  children: [
                    _buildAppBar(context),
                    const Divider(height: 1),
                    Expanded(child: _buildConversationList(isDesktop: true)),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: selected == null
                    ? Center(
                        child: Text(
                          '选择一个会话开始聊天',
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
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

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final server = widget.backend.serverInfo;
    final profile = widget.backend.currentProfile;
    final session = widget.backend.currentSession;
    final displayName =
        profile?.displayName ?? session?.displayName ?? session?.uid ?? '';
    final avatarUrl = widget.backend.resolveMediaUrl(
      profile?.avatarUrl ?? session?.avatarUrl,
    );

    return AppBar(
      titleSpacing: 12,
      title: Row(
        children: [
          Tooltip(
            message: '编辑个人资料',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: _openProfile,
              child: QingyuAvatar(imageUrl: avatarUrl, size: 34),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName.isEmpty ? '青屿' : displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  server.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '设置',
          onPressed: _openSettings,
          icon: const Icon(Icons.settings_outlined),
        ),
      ],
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

  Widget _buildConversationList({required bool isDesktop}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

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
              Icon(Icons.error_outline_rounded, size: 40, color: colors.error),
              const SizedBox(height: 12),
              Text(_errorText!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: _loadConversations,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final q = _roomQuery.trim().toLowerCase();
    final visibleList = _conversations.where((c) {
      if (_hiddenRoomIds.contains(c.id)) return false;
      if (q.isEmpty) return true;
      return c.title.toLowerCase().contains(q) ||
          c.id.toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: TextField(
            controller: _roomSearchController,
            onChanged: (v) => setState(() => _roomQuery = v),
            decoration: InputDecoration(
              hintText: '搜索会话...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _roomQuery.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _roomSearchController.clear();
                        setState(() => _roomQuery = '');
                      },
                    ),
              isDense: true,
              filled: true,
              fillColor: colors.surfaceContainerHighest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Expanded(
          child: visibleList.isEmpty
              ? RefreshIndicator(
                  onRefresh: _loadConversations,
                  child: ListView(
                    children: [
                      SizedBox(
                        height: 240,
                        child: Center(
                          child: Text(
                            _roomQuery.isEmpty ? '暂无会话' : '没有匹配的会话',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadConversations,
                  child: ListView.separated(
                    itemCount: visibleList.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 74),
                    itemBuilder: (context, index) {
                      final conv = visibleList[index];
                      final isGroup = conv.type == ConversationType.group;
                      final selected = isDesktop && conv.id == _selectedId;
                      final convAvatar =
                          widget.backend.resolveMediaUrl(conv.avatarUrl);

                      return ListTile(
                        selected: selected,
                        selectedTileColor:
                            colors.secondaryContainer.withValues(alpha: 0.45),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 6,
                        ),
                        leading: QingyuAvatar(
                          imageUrl: convAvatar,
                          size: 44,
                          isGroup: isGroup,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                conv.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _formatTime(conv.lastMessageAt),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  conv.lastMessagePreview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (conv.unreadCount > 0) ...[
                                const SizedBox(width: 8),
                                Badge(label: Text('${conv.unreadCount}')),
                              ],
                            ],
                          ),
                        ),
                        onLongPress: () => _showRoomMenu(conv),
                        onTap: () {
                          if (isDesktop) {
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
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
