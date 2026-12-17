import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/file_actions.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/user_avatar.dart';

/// 全屏用户/好友/机器人资料页（对齐微信极简分组风格 + 海雾青屿深浅适配）。
class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({
    super.key,
    required this.backend,
    required this.uid,
    this.initialUser,
    this.fallbackName,
    this.fallbackAvatar,
    this.onOpenRoom,
    this.onSearchMessages,
    this.onClearLocalHistory,
    this.onFriendChanged,
  });

  final QingyuBackend backend;
  final int uid;
  final UserProfile? initialUser;
  final String? fallbackName;
  final String? fallbackAvatar;
  final Future<void> Function(String roomId)? onOpenRoom;
  final VoidCallback? onSearchMessages;
  final Future<void> Function()? onClearLocalHistory;
  final Future<void> Function()? onFriendChanged;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  UserProfile? _user;
  bool _loading = true;
  bool _busy = false;

  int get _myUid =>
      int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;

  String get _myUidStr => widget.backend.currentSession?.uid ?? '';

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  bool get _isSelf => widget.uid == _myUid;

  bool get _isBot =>
      (_user?.role ?? widget.initialUser?.role) == 'bot' ||
      widget.uid >= 90001;

  bool get _isFriend =>
      (_user?.friendshipStatus ?? widget.initialUser?.friendshipStatus) ==
      'accepted';

  String? get _remark =>
      _isSelf ? null : _cache.getUserRemark(_myUidStr, '${widget.uid}');

  String get _originalName {
    final u = _user ?? widget.initialUser;
    if (u != null && u.displayName.isNotEmpty) return u.displayName;
    if (widget.fallbackName != null && widget.fallbackName!.trim().isNotEmpty) {
      return widget.fallbackName!.trim();
    }
    return 'UID ${widget.uid}';
  }

  String get _displayName => _remark ?? _originalName;

  String? get _avatarRaw =>
      _user?.avatarUrl ?? widget.initialUser?.avatarUrl ?? widget.fallbackAvatar;

  @override
  void initState() {
    super.initState();
    _user = widget.initialUser;
    _fetchLatest();
  }

  Future<void> _fetchLatest() async {
    try {
      final fetched = await widget.backend.searchUser(widget.uid);
      if (!mounted) return;
      setState(() {
        if (fetched != null) _user = fetched;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copyUid() async {
    await Clipboard.setData(ClipboardData(text: widget.uid.toString()));
    _toast('UID 已复制');
  }

  Future<void> _startChat() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final roomId = await widget.backend.createDm(widget.uid);
      if (!mounted) return;
      Navigator.of(context).pop();
      if (widget.onOpenRoom != null) {
        await widget.onOpenRoom!(roomId);
      }
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFriend() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.backend.sendFriendRequest(widget.uid);
      if (!mounted) return;
      _toast(_isBot ? '已添加机器人为好友' : '好友申请已发送');
      await _fetchLatest();
      if (widget.onFriendChanged != null) {
        await widget.onFriendChanged!();
      }
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteFriend() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除好友'),
        content: Text('确定删除「$_displayName」吗？删除后将解除好友关系并移出联系人列表。'),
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
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.backend.deleteFriend(widget.uid);
      if (widget.onFriendChanged != null) {
        await widget.onFriendChanged!();
      }
      if (!mounted) return;
      _toast('已删除好友');
      Navigator.of(context).pop(true);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openAvatarPreview(String url) {
    var saving = false;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => Navigator.of(ctx).pop(),
                  child: Center(
                    child: InteractiveViewer(
                      minScale: 0.6,
                      maxScale: 4,
                      child: Image.network(url, fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.paddingOf(ctx).top + 12,
                right: 16,
                child: IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.16),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.close_rounded, size: 22),
                  tooltip: '关闭',
                ),
              ),
              Positioned(
                bottom: MediaQuery.paddingOf(ctx).bottom + 28,
                left: 0,
                right: 0,
                child: Center(
                  child: FilledButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            setModalState(() => saving = true);
                            try {
                              final result = await ChatFileActions.save(
                                url,
                                'avatar_${widget.uid}.jpg',
                                'image/jpeg',
                              );
                              _toast(result);
                            } catch (e) {
                              _toast(e.toString().replaceFirst('Exception: ', ''));
                            } finally {
                              if (ctx.mounted) {
                                setModalState(() => saving = false);
                              }
                            }
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(saving ? '正在保存...' : '保存头像'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editRemark() async {
    if (_isSelf) return;
    final current = _remark ?? '';
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设置备注名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          decoration: InputDecoration(
            labelText: '备注',
            hintText: '留空恢复原昵称（$_originalName）',
            isDense: true,
          ),
        ),
        actions: [
          if (current.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: const Text('清空备注'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null) return;
    await _cache.saveUserRemark(_myUidStr, '${widget.uid}', result);
    if (!mounted) return;
    setState(() {});
    _toast(result.isEmpty ? '已清空备注' : '备注已保存');
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final avatarUrl = widget.backend.resolveMediaUrl(_avatarRaw);
    final surface = Haiwu.surface(context);
    final dividerColor = Haiwu.divider(context);
    final secondary = Haiwu.textSecondary(context);
    final statusLabel = _isSelf
        ? '当前登录账号'
        : _isBot
            ? '机器人 · 在线'
            : (_isFriend ? '青屿好友' : '青屿用户');
    final joinedText = _formatDate(_user?.createdAt);

    return Scaffold(
      backgroundColor: Haiwu.canvas(context),
      appBar: AppBar(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
        ),
      ),
      body: ListView(
        children: [
          // 顶部主信息块（圆角方形大头像 + 备注/昵称 + UID + 状态）
          Container(
            color: surface,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: avatarUrl != null && avatarUrl.isNotEmpty
                      ? () => _openAvatarPreview(avatarUrl)
                      : null,
                  child: QingyuAvatar(
                    imageUrl: avatarUrl,
                    size: 68,
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                color: Haiwu.textPrimary(context),
                              ),
                            ),
                          ),
                          if (_isBot) ...[
                            const SizedBox(width: 8),
                            const BotBadge(),
                          ],
                        ],
                      ),
                      if (_remark != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          '昵称：$_originalName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: secondary),
                        ),
                      ],
                      const SizedBox(height: 6),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: _copyUid,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'UID: ${widget.uid}',
                              style: TextStyle(fontSize: 13.5, color: secondary),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              Icons.copy_rounded,
                              size: 13,
                              color: secondary,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        joinedText.isNotEmpty
                            ? '$statusLabel · 注册于 $joinedText'
                            : statusLabel,
                        style: TextStyle(fontSize: 12.5, color: secondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (!_isSelf ||
              widget.onSearchMessages != null ||
              widget.onClearLocalHistory != null) ...[
            const SizedBox(height: 8),

            // 资料与会话操作分组（去掉重复的 UID 栏，新增备注设置）
            Container(
              color: surface,
              child: Column(
                children: [
                  if (!_isSelf)
                    _actionTile(
                      context,
                      title: '备注',
                      trailingValue: _remark ?? '未设置',
                      onTap: _editRemark,
                    ),
                  if (widget.onSearchMessages != null) ...[
                    if (!_isSelf) Container(height: 0.5, color: dividerColor),
                    _actionTile(
                      context,
                      title: '查找聊天内容',
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onSearchMessages!();
                      },
                    ),
                  ],
                  if (widget.onClearLocalHistory != null) ...[
                    if (!_isSelf || widget.onSearchMessages != null)
                      Container(height: 0.5, color: dividerColor),
                    _actionTile(
                      context,
                      title: '清空本地聊天记录',
                      onTap: () async {
                        await widget.onClearLocalHistory!();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],

          if (!_isSelf) ...[
            const SizedBox(height: 8),
            Container(
              color: surface,
              child: Column(
                children: [
                  if (_isFriend || widget.onOpenRoom != null && !_isBot)
                    _centerButtonRow(
                      context,
                      icon: Icons.chat_bubble_outline_rounded,
                      label: '发消息',
                      color: Haiwu.accent(context),
                      busy: _busy,
                      onTap: _startChat,
                    ),
                  if (!_isFriend && !_loading) ...[
                    if (widget.onOpenRoom != null && !_isBot)
                      Container(height: 0.5, color: dividerColor),
                    _centerButtonRow(
                      context,
                      icon: Icons.person_add_alt_1_rounded,
                      label: _isBot ? '添加机器人' : '添加到通讯录',
                      color: Haiwu.accent(context),
                      busy: _busy,
                      onTap: _addFriend,
                    ),
                  ],
                ],
              ),
            ),
          ],

          if (_isFriend && !_isSelf) ...[
            const SizedBox(height: 8),
            Container(
              color: surface,
              child: _centerButtonRow(
                context,
                icon: Icons.person_remove_outlined,
                label: '删除好友',
                color: Theme.of(context).colorScheme.error,
                busy: _busy,
                onTap: _deleteFriend,
              ),
            ),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _actionTile(
    BuildContext context, {
    required String title,
    String? trailingValue,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 54,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 15.5,
                  color: Haiwu.textPrimary(context),
                ),
              ),
              const Spacer(),
              if (trailingValue != null) ...[
                Text(
                  trailingValue,
                  style: TextStyle(
                    fontSize: 14,
                    color: Haiwu.textSecondary(context),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: Haiwu.textSecondary(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _centerButtonRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required bool busy,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: busy ? null : onTap,
      child: SizedBox(
        height: 56,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            else
              Icon(icon, size: 20, color: color),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
