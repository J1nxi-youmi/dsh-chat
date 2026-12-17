import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_local_cache.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/user_avatar.dart';
import 'user_profile_screen.dart';

/// 全屏群聊详情与管理页：群成员网格、换群头像、勾选好友拉人、改群名、设管理、转让群主、退群/解散。
class GroupDetailScreen extends StatefulWidget {
  const GroupDetailScreen({
    super.key,
    required this.backend,
    required this.conversation,
    this.initialMembers,
    this.onOpenRoom,
    this.onRefreshNeeded,
    this.onSearchMessages,
    this.onClearLocalHistory,
    this.onTitleUpdated,
    this.onAvatarUpdated,
  });

  final QingyuBackend backend;
  final Conversation conversation;
  final List<RoomMember>? initialMembers;
  final Future<void> Function(String roomId)? onOpenRoom;
  final Future<void> Function()? onRefreshNeeded;
  final VoidCallback? onSearchMessages;
  final Future<void> Function()? onClearLocalHistory;
  final ValueChanged<String>? onTitleUpdated;
  final ValueChanged<String>? onAvatarUpdated;

  @override
  State<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  static const int _maxAvatarBytes = 10 * 1024 * 1024;

  List<RoomMember> _members = const <RoomMember>[];
  late String _title;
  String? _avatarUrl;
  Uint8List? _pendingAvatarBytes;
  bool _loadingMembers = true;
  bool _uploadingAvatar = false;
  bool _busy = false;

  HostLocalCache get _cache => HostLocalCache(widget.backend.serverInfo.host);

  int get _myUid =>
      int.tryParse(widget.backend.currentSession?.uid ?? '') ?? 0;

  String get _myUidStr => widget.backend.currentSession?.uid ?? '';

  String? get _groupRemark =>
      _cache.getGroupRemark(_myUidStr, widget.conversation.id);

  String? get _selfGroupNickname =>
      _cache.getGroupSelfNickname(_myUidStr, widget.conversation.id);

  String get _myRole {
    for (final m in _members) {
      if (m.uid == _myUid) return m.role;
    }
    return widget.conversation.myRole;
  }

  bool get _isOwner => _myRole == 'owner';
  bool get _isAdminOrOwner => _myRole == 'owner' || _myRole == 'admin';

  String get _gidLabel {
    final id = widget.conversation.id;
    return id.startsWith('group:') ? id.substring('group:'.length) : id;
  }

  String _roleLabel(String role) => switch (role) {
        'owner' => '群主',
        'admin' => '管理员',
        _ => '成员',
      };

  @override
  void initState() {
    super.initState();
    _title = widget.conversation.title;
    _avatarUrl = widget.conversation.avatarUrl;

    // 首帧同步命中已传入或内存缓存的群成员列表，零转圈秒开群聊信息页
    final seeded = widget.initialMembers;
    if (seeded != null && seeded.isNotEmpty) {
      _members = List<RoomMember>.of(seeded);
      _loadingMembers = false;
    } else {
      final mem = _cache.getMemoryRoomMembers(widget.conversation.id);
      if (mem != null && mem.isNotEmpty) {
        _members = mem;
        _loadingMembers = false;
      }
    }
    unawaited(_loadMembers());
  }

  Future<void> _loadMembers() async {
    if (_members.isEmpty) {
      final disk = await _cache.loadCachedRoomMembers(widget.conversation.id);
      if (mounted && disk.isNotEmpty) {
        setState(() {
          _members = disk;
          _loadingMembers = false;
        });
      }
    }
    try {
      final list = await widget.backend.fetchRoomMembers(widget.conversation.id);
      unawaited(_cache.saveCachedRoomMembers(widget.conversation.id, list));
      if (!mounted) return;
      setState(() {
        _members = list;
        _loadingMembers = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMembers = false);
      if (_members.isEmpty) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  String? _detectImageMime(String filename, Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    final lower = filename.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return null;
  }

  Future<void> _changeGroupAvatar() async {
    if (_uploadingAvatar || _busy) return;
    if (!_isAdminOrOwner) {
      final resolved = widget.backend.resolveMediaUrl(_avatarUrl);
      if (resolved != null && resolved.isNotEmpty) {
        await _previewGroupAvatar(resolved);
      } else {
        _toast('仅群主或管理员可以更换群头像');
      }
      return;
    }

    try {
      final files = await FilePicker.pickFiles(type: FileType.image);
      if (files.isEmpty) return;
      final picked = files.first;
      final path = picked.path;
      if (path == null || path.isEmpty) {
        _toast('无法读取所选图片，请重新选择');
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) {
        _toast('图片内容为空，请重新选择');
        return;
      }
      if (bytes.length > _maxAvatarBytes) {
        _toast('群头像大小不能超过 10MB');
        return;
      }
      final mime = _detectImageMime(picked.name, bytes);
      if (mime == null) {
        _toast('群头像仅支持 jpg、png、webp 格式');
        return;
      }
      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = bytes;
        _uploadingAvatar = true;
      });
      final newUrl = await widget.backend.uploadGroupAvatar(
        roomId: widget.conversation.id,
        bytes: bytes,
        filename: picked.name,
        contentType: mime,
      );
      if (!mounted) return;
      setState(() {
        _avatarUrl = newUrl;
        _pendingAvatarBytes = null;
        _uploadingAvatar = false;
      });
      widget.onAvatarUpdated?.call(newUrl);
      if (widget.onRefreshNeeded != null) {
        unawaited(widget.onRefreshNeeded!());
      }
      _toast('群头像已更新');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingAvatarBytes = null;
        _uploadingAvatar = false;
      });
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _previewGroupAvatar(String url) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Center(
            child: InteractiveViewer(
              child: Image.network(url, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _editGroupRemark() async {
    final current = _groupRemark ?? '';
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('设置群聊备注'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          decoration: InputDecoration(
            labelText: '群聊备注（仅自己可见）',
            hintText: '留空恢复原群名（$_title）',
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
    await _cache.saveGroupRemark(_myUidStr, widget.conversation.id, result);
    if (!mounted) return;
    setState(() {});
    _toast(result.isEmpty ? '已清空群聊备注' : '群聊备注已保存');
  }

  Future<void> _editSelfGroupNickname() async {
    final current = _selfGroupNickname ?? '';
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('我在本群的昵称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 32,
          decoration: const InputDecoration(
            labelText: '本群昵称',
            hintText: '留空恢复账号默认昵称',
            isDense: true,
          ),
        ),
        actions: [
          if (current.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: const Text('恢复默认'),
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
    await _cache.saveGroupSelfNickname(
      _myUidStr,
      widget.conversation.id,
      result,
    );
    if (!mounted) return;
    setState(() {});
    _toast(result.isEmpty ? '已恢复默认昵称' : '本群昵称已保存');
  }

  Future<void> _renameGroup() async {
    if (!_isAdminOrOwner) return;
    final ctrl = TextEditingController(text: _title);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改群聊名称'),
        content: TextField(
          controller: ctrl,
          maxLength: 64,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '群聊名称',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isEmpty) return;
              Navigator.of(ctx).pop(v);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || next == _title) return;
    setState(() => _busy = true);
    try {
      final updated =
          await widget.backend.updateGroupTitle(widget.conversation.id, next);
      if (!mounted) return;
      setState(() => _title = updated);
      widget.onTitleUpdated?.call(updated);
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      _toast('群名称已更新');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openInviteMembersSheet() async {
    List<UserProfile> friends = const <UserProfile>[];
    try {
      friends = (await widget.backend.fetchFriends()).friends;
    } catch (_) {}
    if (!mounted) return;

    final existingUids = _members.map((m) => m.uid).toSet();
    final candidates = friends
        .where((f) => !existingUids.contains(int.tryParse(f.uid) ?? -1))
        .toList();
    final selected = <int>{};
    final uidCtrl = TextEditingController();
    String? err;

    final added = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              20 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '邀请成员进群',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: uidCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '或直接输入 UID 邀请（可选）',
                    hintText: '例如 10002',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                if (candidates.isNotEmpty) ...[
                  Text(
                    '从好友中选择',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Haiwu.textSecondary(ctx),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: candidates.length,
                      itemBuilder: (_, idx) {
                        final f = candidates[idx];
                        final uid = int.tryParse(f.uid) ?? 0;
                        final checked = selected.contains(uid);
                        return CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: checked,
                          secondary: QingyuAvatar(
                            imageUrl:
                                widget.backend.resolveMediaUrl(f.avatarUrl),
                            size: 34,
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  f.displayName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (f.role == 'bot') ...[
                                const SizedBox(width: 6),
                                const BotBadge(dense: true),
                              ],
                            ],
                          ),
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
                ] else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '所有好友均已在群内，可上方直接输入 UID 邀请。',
                      style: TextStyle(
                        fontSize: 13,
                        color: Haiwu.textSecondary(ctx),
                      ),
                    ),
                  ),
                if (err != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    err!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () {
                    final uids = <int>{...selected};
                    final raw = uidCtrl.text.trim();
                    if (raw.isNotEmpty) {
                      final parsed = int.tryParse(raw);
                      if (parsed == null || parsed <= 0) {
                        setLocal(() => err = '请输入有效的数字 UID');
                        return;
                      }
                      uids.add(parsed);
                    }
                    if (uids.isEmpty) {
                      setLocal(() => err = '请至少勾选一位好友或输入一个 UID');
                      return;
                    }
                    Navigator.of(ctx).pop(uids.toList());
                  },
                  child: const Text('确认邀请'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    uidCtrl.dispose();
    if (added == null || added.isEmpty) return;

    setState(() => _busy = true);
    try {
      final updated =
          await widget.backend.addGroupMembers(widget.conversation.id, added);
      if (!mounted) return;
      setState(() => _members = updated);
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      _toast('已邀请进群');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openMemberActions(RoomMember m) async {
    final canKick = _isAdminOrOwner &&
        m.uid != _myUid &&
        m.role != 'owner' &&
        (_isOwner || m.role != 'admin');
    final canManageRole = _isOwner && m.uid != _myUid && m.role != 'owner';
    final canTransfer = _isOwner && m.uid != _myUid;

    if (!canKick && !canManageRole && !canTransfer) {
      _openMemberProfile(m);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: QingyuAvatar(
                imageUrl: widget.backend.resolveMediaUrl(m.avatarUrl),
                size: 38,
              ),
              title: Text(m.nickname),
              subtitle: Text('UID: ${m.uid} · ${_roleLabel(m.role)}'),
            ),
            const Divider(height: 0.5),
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('查看个人资料'),
              onTap: () {
                Navigator.of(ctx).pop();
                _openMemberProfile(m);
              },
            ),
            if (canManageRole)
              ListTile(
                leading: Icon(
                  m.role == 'admin'
                      ? Icons.remove_moderator_outlined
                      : Icons.admin_panel_settings_outlined,
                ),
                title: Text(m.role == 'admin' ? '取消群管理员' : '设为群管理员'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _toggleAdmin(m);
                },
              ),
            if (canTransfer)
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded),
                title: const Text('转让群主给 TA'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _transferOwner(m);
                },
              ),
            if (canKick)
              ListTile(
                leading: Icon(
                  Icons.person_remove_outlined,
                  color: Theme.of(ctx).colorScheme.error,
                ),
                title: Text(
                  '移出群聊',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _kickMember(m);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _openMemberProfile(RoomMember m) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          backend: widget.backend,
          uid: m.uid,
          fallbackName: m.nickname,
          fallbackAvatar: m.avatarUrl,
          onOpenRoom: widget.onOpenRoom,
          onFriendChanged: widget.onRefreshNeeded,
        ),
      ),
    );
  }

  Future<void> _toggleAdmin(RoomMember m) async {
    final nextRole = m.role == 'admin' ? 'member' : 'admin';
    setState(() => _busy = true);
    try {
      await widget.backend
          .updateGroupMemberRole(widget.conversation.id, m.uid, nextRole);
      await _loadMembers();
      _toast(nextRole == 'admin' ? '已设为群管理员' : '已取消群管理员');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _kickMember(RoomMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移出群聊'),
        content: Text('确定将「${m.nickname}」移出群聊吗？'),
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
            child: const Text('移出'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.backend.removeGroupMember(widget.conversation.id, m.uid);
      await _loadMembers();
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      _toast('已将 ${m.nickname} 移出群聊');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openKickPickerSheet() async {
    final removable = _members
        .where(
          (m) =>
              m.uid != _myUid &&
              m.role != 'owner' &&
              (_isOwner || m.role != 'admin'),
        )
        .toList();
    if (removable.isEmpty) {
      _toast('没有可移出的成员');
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选择要移出的成员',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: removable.length,
                itemBuilder: (_, idx) {
                  final m = removable[idx];
                  return ListTile(
                    leading: QingyuAvatar(
                      imageUrl: widget.backend.resolveMediaUrl(m.avatarUrl),
                      size: 36,
                    ),
                    title: Text(m.nickname),
                    subtitle: Text('UID: ${m.uid} · ${_roleLabel(m.role)}'),
                    trailing: Text(
                      '移出',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _kickMember(m);
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _openTransferPickerSheet() async {
    final others = _members.where((m) => m.uid != _myUid).toList();
    if (others.isEmpty) {
      _toast('群内没有其他成员可转让');
      return;
    }
    final target = await showModalBottomSheet<RoomMember>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '选择新群主',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: others.length,
                itemBuilder: (_, idx) {
                  final m = others[idx];
                  return ListTile(
                    leading: QingyuAvatar(
                      imageUrl: widget.backend.resolveMediaUrl(m.avatarUrl),
                      size: 36,
                    ),
                    title: Text(m.nickname),
                    subtitle: Text('UID: ${m.uid} · ${_roleLabel(m.role)}'),
                    onTap: () => Navigator.of(ctx).pop(m),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (target != null) {
      await _transferOwner(target);
    }
  }

  Future<void> _transferOwner(RoomMember target) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('转让群主'),
        content: Text('确定将群主身份转让给「${target.nickname}」吗？转让后你将变为普通群成员。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认转让'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await widget.backend
          .transferGroupOwner(widget.conversation.id, target.uid);
      await _loadMembers();
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      _toast('已将群主转让给 ${target.nickname}');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leaveGroup() async {
    final otherCount = _members.where((m) => m.uid != _myUid).length;
    final content = _isOwner
        ? (otherCount > 0
            ? '你是群主，退出后群主身份会自动顺延给管理员或最早加入的成员。确定退出吗？'
            : '群内只剩你一人，退出后将自动解散该群聊并清空记录。确定退出吗？')
        : '退出后将不再接收该群聊消息，且群聊会从你的列表移除。确定退出吗？';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出群聊'),
        content: Text(content),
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
    setState(() => _busy = true);
    try {
      await widget.backend.removeGroupMember(widget.conversation.id, _myUid);
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      if (!mounted) return;
      _toast('已退出群聊');
      Navigator.of(context).pop('left');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dissolveGroup() async {
    if (!_isOwner) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解散群聊'),
        content: Text('确定彻底解散「$_title」吗？所有成员都将被移出，群聊与历史消息不可恢复。'),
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
            child: const Text('解散'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.backend.dissolveGroup(widget.conversation.id);
      if (widget.onRefreshNeeded != null) await widget.onRefreshNeeded!();
      if (!mounted) return;
      _toast('群聊已解散');
      Navigator.of(context).pop('left');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = Haiwu.surface(context);
    final divider = Haiwu.divider(context);
    final secondary = Haiwu.textSecondary(context);
    final hasRemovable = _isAdminOrOwner &&
        _members.any(
          (m) =>
              m.uid != _myUid &&
              m.role != 'owner' &&
              (_isOwner || m.role != 'admin'),
        );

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
        title: Text(
          _members.isEmpty ? '群聊信息' : '群聊信息（${_members.length}）',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: Haiwu.textPrimary(context),
          ),
        ),
      ),
      body: ListView(
        children: [
          // 1. 群成员头像网格卡片
          Container(
            color: surface,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: _members.isEmpty && _loadingMembers
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
                    ),
                  )
                : Wrap(
                    spacing: 12,
                    runSpacing: 14,
                    children: [
                      for (final m in _members) _memberGridTile(context, m),
                      _gridActionTile(
                        context,
                        icon: Icons.add_rounded,
                        label: '邀请',
                        onTap: _busy ? null : _openInviteMembersSheet,
                      ),
                      if (hasRemovable)
                        _gridActionTile(
                          context,
                          icon: Icons.remove_rounded,
                          label: '移出',
                          onTap: _busy ? null : _openKickPickerSheet,
                        ),
                    ],
                  ),
          ),

          const SizedBox(height: 8),

          // 2. 群基础设置分组
          Container(
            color: surface,
            child: Column(
              children: [
                InkWell(
                  onTap: _uploadingAvatar ? null : _changeGroupAvatar,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Text(
                          '群头像',
                          style: TextStyle(
                            fontSize: 15.5,
                            color: Haiwu.textPrimary(context),
                          ),
                        ),
                        const Spacer(),
                        if (_uploadingAvatar) ...[
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 10),
                        ],
                        QingyuAvatar(
                          imageUrl: widget.backend.resolveMediaUrl(_avatarUrl),
                          previewBytes: _pendingAvatarBytes,
                          size: 40,
                          isGroup: true,
                        ),
                        if (_isAdminOrOwner) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: secondary,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(height: 0.5, color: divider),
                _infoRow(
                  context,
                  title: '群聊名称',
                  value: _title,
                  showArrow: _isAdminOrOwner,
                  onTap: _isAdminOrOwner ? _renameGroup : null,
                ),
                Container(height: 0.5, color: divider),
                _infoRow(
                  context,
                  title: '群聊备注',
                  value: _groupRemark ?? '未设置',
                  showArrow: true,
                  onTap: _editGroupRemark,
                ),
                Container(height: 0.5, color: divider),
                _infoRow(
                  context,
                  title: '我在本群的昵称',
                  value: _selfGroupNickname ?? '未设置',
                  showArrow: true,
                  onTap: _editSelfGroupNickname,
                ),
                      Container(height: 0.5, color: divider),
                      _infoRow(
                        context,
                        title: '群号（GID）',
                        value: _gidLabel,
                        showArrow: true,
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _gidLabel),
                          );
                          _toast('群号已复制');
                        },
                      ),
                      Container(height: 0.5, color: divider),
                      _infoRow(
                        context,
                        title: '我在本群的身份',
                        value: _roleLabel(_myRole),
                        showArrow: false,
                      ),
                      if (_isOwner && _members.length > 1) ...[
                        Container(height: 0.5, color: divider),
                        _infoRow(
                          context,
                          title: '转让群主',
                          value: '',
                          showArrow: true,
                          onTap: _busy ? null : _openTransferPickerSheet,
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 8),

                // 3. 聊天快捷操作分组
                Container(
                  color: surface,
                  child: Column(
                    children: [
                      if (widget.onOpenRoom != null) ...[
                        _centerRow(
                          context,
                          icon: Icons.forum_outlined,
                          label: '进入群聊',
                          color: Haiwu.accent(context),
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onOpenRoom!(widget.conversation.id);
                          },
                        ),
                        if (widget.onSearchMessages != null ||
                            widget.onClearLocalHistory != null)
                          Container(height: 0.5, color: divider),
                      ],
                      if (widget.onSearchMessages != null) ...[
                        _infoRow(
                          context,
                          title: '查找聊天内容',
                          value: '',
                          showArrow: true,
                          onTap: () {
                            Navigator.of(context).pop();
                            widget.onSearchMessages!();
                          },
                        ),
                        if (widget.onClearLocalHistory != null)
                          Container(height: 0.5, color: divider),
                      ],
                      if (widget.onClearLocalHistory != null)
                        _infoRow(
                          context,
                          title: '清空本地聊天记录',
                          value: '',
                          showArrow: true,
                          onTap: () async {
                            await widget.onClearLocalHistory!();
                            if (context.mounted) Navigator.of(context).pop();
                          },
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 8),

                // 4. 退出与解散危险操作分组
                Container(
                  color: surface,
                  child: Column(
                    children: [
                      _centerRow(
                        context,
                        icon: Icons.logout_rounded,
                        label: '退出群聊',
                        color: Theme.of(context).colorScheme.error,
                        onTap: _busy ? null : _leaveGroup,
                      ),
                      if (_isOwner) ...[
                        Container(height: 0.5, color: divider),
                        _centerRow(
                          context,
                          icon: Icons.delete_forever_outlined,
                          label: '解散群聊',
                          color: Theme.of(context).colorScheme.error,
                          onTap: _busy ? null : _dissolveGroup,
                        ),
                      ],
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  child: Text(
                    _isOwner
                        ? '提示：点击上方成员头像可查看资料、设管理员、转让群主或移出群聊。'
                        : '提示：点击上方成员头像可查看个人资料。',
                    style: TextStyle(fontSize: 12, color: secondary),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _memberGridTile(BuildContext context, RoomMember m) {
    final avatarUrl = widget.backend.resolveMediaUrl(m.avatarUrl);
    final displayName = m.uid == _myUid
        ? (_selfGroupNickname ?? m.nickname)
        : _cache.resolveUserDisplayName(_myUidStr, '${m.uid}', m.nickname);
    final badgeText = m.role == 'owner'
        ? '群主'
        : m.role == 'admin'
            ? '管理'
            : (m.userRole == 'bot' || m.uid >= 90001 ? 'BOT' : null);

    return GestureDetector(
      onTap: () => _openMemberActions(m),
      child: SizedBox(
        width: 58,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                QingyuAvatar(
                  imageUrl: avatarUrl,
                  size: 48,
                  borderRadius: BorderRadius.circular(12),
                ),
                if (badgeText != null)
                  Positioned(
                    right: -4,
                    bottom: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: m.role == 'owner'
                            ? Haiwu.brand
                            : m.role == 'admin'
                                ? const Color(0xFF0284C7)
                                : const Color(0xFF0369A1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badgeText,
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                color: Haiwu.textSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _gridActionTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 58,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: Haiwu.surfaceAlt(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Haiwu.divider(context),
                  width: 0.8,
                ),
              ),
              child: Icon(
                icon,
                size: 24,
                color: Haiwu.textSecondary(context),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: Haiwu.textSecondary(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(
    BuildContext context, {
    required String title,
    required String value,
    required bool showArrow,
    VoidCallback? onTap,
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
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 14,
                    color: Haiwu.textSecondary(context),
                  ),
                ),
              ),
              if (showArrow) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Haiwu.textSecondary(context),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _centerRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 56,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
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
