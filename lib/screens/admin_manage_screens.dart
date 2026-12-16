import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/update_service.dart';
import '../widgets/user_avatar.dart';

/// 已登录设备管理页
class DevicesManageScreen extends StatefulWidget {
  const DevicesManageScreen({super.key, required this.backend});

  final QingyuBackend backend;

  @override
  State<DevicesManageScreen> createState() => _DevicesManageScreenState();
}

class _DevicesManageScreenState extends State<DevicesManageScreen> {
  List<DeviceInfo> _devices = const <DeviceInfo>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.backend.fetchDevices();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('登录设备管理')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: _devices.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, idx) {
                  final d = _devices[idx];
                  return Card(
                    elevation: 0,
                    child: ListTile(
                      leading: Icon(
                        d.platform == 'android'
                            ? Icons.phone_android
                            : Icons.laptop_windows,
                      ),
                      title: Text(
                        '${d.deviceName} (${d.platform})${d.current ? ' · 当前设备' : ''}',
                      ),
                      subtitle: Text('最近活跃：${d.lastSeenAt.toLocal()}'),
                      trailing: d.current
                          ? null
                          : TextButton(
                              onPressed: () async {
                                try {
                                  await widget.backend.revokeDevice(d.id);
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('已吊销该设备')),
                                  );
                                  await _load();
                                } catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        e
                                            .toString()
                                            .replaceFirst('Exception: ', ''),
                                      ),
                                    ),
                                  );
                                }
                              },
                              child: const Text('吊销'),
                            ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// 管理员邀请码管理页（仅 uid === 10001 & role === 'admin'）
class InvitesManageScreen extends StatefulWidget {
  const InvitesManageScreen({super.key, required this.backend});

  final QingyuBackend backend;

  @override
  State<InvitesManageScreen> createState() => _InvitesManageScreenState();
}

class _InvitesManageScreenState extends State<InvitesManageScreen> {
  List<InviteCodeItem> _invites = const <InviteCodeItem>[];
  bool _loading = true;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.backend.fetchInvites();
      if (!mounted) return;
      setState(() {
        _invites = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _createInvite() async {
    if (_creating) return;
    setState(() => _creating = true);
    try {
      final created = await widget.backend.createInvite(expiresInHours: 72);
      await Clipboard.setData(ClipboardData(text: created.code));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已生成并复制邀请码：${created.code}')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('邀请码管理')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _creating ? null : _createInvite,
        icon: const Icon(Icons.add),
        label: const Text('生成邀请码'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _invites.isEmpty
                  ? const Center(child: Text('暂无邀请码，点击右下角生成'))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 84),
                      itemCount: _invites.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, idx) {
                        final inv = _invites[idx];
                        return Card(
                          elevation: 0,
                          child: ListTile(
                            title: SelectableText(
                              inv.code,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            subtitle: Text(
                              '状态：${inv.status}${inv.usedBy != null ? ' · 使用者 UID ${inv.usedBy}' : ''}',
                            ),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                IconButton(
                                  tooltip: '复制',
                                  icon: const Icon(Icons.copy_rounded),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: inv.code),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('已复制邀请码')),
                                    );
                                  },
                                ),
                                if (inv.usedBy == null)
                                  IconButton(
                                    tooltip: '作废',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      try {
                                        await widget.backend
                                            .deleteInvite(inv.code);
                                        await _load();
                                      } catch (e) {
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              e.toString().replaceFirst(
                                                  'Exception: ', ''),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}

/// 管理员 Bot 账号管理页（仅 uid === 10001 & role === 'admin'）
class BotsManageScreen extends StatefulWidget {
  const BotsManageScreen({super.key, required this.backend});

  final QingyuBackend backend;

  @override
  State<BotsManageScreen> createState() => _BotsManageScreenState();
}

class _BotsManageScreenState extends State<BotsManageScreen> {
  List<BotAccount> _bots = const <BotAccount>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await widget.backend.fetchBots();
      if (!mounted) return;
      setState(() {
        _bots = list;
        _loading = false;
      });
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

  Future<void> _showTokenDialog(String title, String token,
      {String? password}) async {
    await Clipboard.setData(ClipboardData(text: token));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('接入 Token 已自动复制到剪贴板（仅展示一次）：'),
            const SizedBox(height: 8),
            SelectableText(
              token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            if (password != null && password.isNotEmpty) ...[
              const SizedBox(height: 10),
              SelectableText('登录密码：$password'),
            ],
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _createBotDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('创建新 Bot'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Bot 昵称',
            hintText: '例如：DSH、小青',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;

    try {
      final res = await widget.backend.createBot(name);
      await _load();
      await _showTokenDialog(
        '已创建 Bot #${res.bot.uid}',
        res.token,
        password: res.password,
      );
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _renameBot(BotAccount bot) async {
    final ctrl = TextEditingController(text: bot.nickname);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('修改 Bot #${bot.uid} 昵称'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '新昵称',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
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
    if (newName == null || newName.isEmpty) return;
    try {
      await widget.backend.updateBotNickname(bot.uid, newName);
      _toast('Bot 昵称已更新');
      await _load();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _changeBotAvatar(BotAccount bot) async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;
    final picked = files.first;
    final path = picked.path;
    if (path == null || path.isEmpty) return;
    final bytes = await File(path).readAsBytes();
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
      _toast('头像不能为空且不超过 10MB');
      return;
    }
    final lower = picked.name.toLowerCase();
    final contentType = lower.endsWith('.png')
        ? 'image/png'
        : lower.endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg';
    try {
      await widget.backend.uploadBotAvatar(
        botUid: bot.uid,
        bytes: bytes,
        filename: picked.name,
        contentType: contentType,
      );
      _toast('Bot 头像已更新');
      await _load();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Bot 账号管理')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createBotDialog,
        icon: const Icon(Icons.smart_toy_outlined),
        label: const Text('创建 Bot'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _bots.isEmpty
                  ? const Center(child: Text('暂无 Bot 账号，点击右下角创建'))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 84),
                      itemCount: _bots.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, idx) {
                        final bot = _bots[idx];
                        return Card(
                          elevation: 0,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    QingyuAvatar(
                                      imageUrl: widget.backend
                                          .resolveMediaUrl(bot.avatarUrl),
                                      size: 44,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            bot.nickname,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 16,
                                            ),
                                          ),
                                          Text(
                                            'UID: ${bot.uid} · 已签发 Token: ${bot.deviceCount}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () => _renameBot(bot),
                                      child: const Text('改名'),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => _changeBotAvatar(bot),
                                      child: const Text('换头像'),
                                    ),
                                    OutlinedButton(
                                      onPressed: () async {
                                        try {
                                          final tok = await widget.backend
                                              .issueBotToken(bot.uid);
                                          await _load();
                                          await _showTokenDialog(
                                            'Bot #${bot.uid} 新 Token',
                                            tok,
                                          );
                                        } catch (e) {
                                          _toast(e
                                              .toString()
                                              .replaceFirst('Exception: ', ''));
                                        }
                                      },
                                      child: const Text('签发 Token'),
                                    ),
                                    TextButton(
                                      onPressed: () async {
                                        try {
                                          await widget.backend
                                              .deleteBot(bot.uid);
                                          _toast('已删除 Bot #${bot.uid}');
                                          await _load();
                                        } catch (e) {
                                          _toast(e
                                              .toString()
                                              .replaceFirst('Exception: ', ''));
                                        }
                                      },
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}

/// 版本检测与更新页
class AppUpdateScreen extends StatefulWidget {
  const AppUpdateScreen({super.key, required this.currentVersion});

  final String currentVersion;

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen> {
  AppUpdateInfo? _info;
  bool _checking = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final info = await AppUpdateService.checkUpdate(widget.currentVersion);
      if (!mounted) return;
      setState(() {
        _info = info;
        _checking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('关于与更新'),
        actions: [
          IconButton(
            tooltip: '重新检查',
            onPressed: _checking ? null : _check,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            elevation: 0,
            color: colors.surfaceContainerLow,
            child: ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('青屿（Qingyu IM）Android 端'),
              subtitle: Text(
                '当前版本：v${widget.currentVersion}${_info != null ? ' · 最新版本：v${_info!.latestVersion}' : ''}',
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_checking)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Card(
              elevation: 0,
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _error!,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ),
            )
          else if (_info != null) ...[
            Card(
              elevation: 0,
              color: _info!.hasUpdate
                  ? colors.primaryContainer
                  : colors.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _info!.hasUpdate
                      ? '发现新版本 v${_info!.latestVersion}，点击下方下载新版 APK 安装更新'
                      : '当前已是最新版本（v${_info!.latestVersion}）',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: _info!.hasUpdate
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SelectableText(_info!.notes),
              ),
            ),
            const SizedBox(height: 16),
            if (_info!.apkDownloadUrl != null)
              FilledButton.icon(
                onPressed: () {
                  final uri = Uri.tryParse(_info!.apkDownloadUrl!);
                  if (uri != null) {
                    launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                icon: const Icon(Icons.download_rounded),
                label: Text('下载安装包（${_info!.apkName ?? 'dsh-chat.apk'}）'),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () {
                final uri = Uri.tryParse(_info!.releaseUrl);
                if (uri != null) {
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('打开 Release 页面'),
            ),
          ],
        ],
      ),
    );
  }
}
