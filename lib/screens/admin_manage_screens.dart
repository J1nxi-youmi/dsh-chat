import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/update_service.dart';
import '../theme/qingyu_theme.dart';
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
  int? _uploadingBotUid;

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
    if (_uploadingBotUid != null) return;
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
    setState(() => _uploadingBotUid = bot.uid);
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
    } finally {
      if (mounted) setState(() => _uploadingBotUid = null);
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
                                      onPressed: _uploadingBotUid == bot.uid
                                          ? null
                                          : () => _changeBotAvatar(bot),
                                      child: _uploadingBotUid == bot.uid
                                          ? const SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Text('换头像'),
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

/// 版本检测与 App 内下载更新页（海雾青屿视觉 + 流式进度条 + 拉起系统安装器）。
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

  bool _downloading = false;
  double _progress = 0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  UpdateCancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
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

  Future<void> _startDownload(AppUpdateInfo info) async {
    if (_downloading) return;
    final token = UpdateCancelToken();
    setState(() {
      _downloading = true;
      _progress = 0;
      _receivedBytes = 0;
      _totalBytes = info.apkSize ?? 0;
      _cancelToken = token;
    });
    try {
      final message = await AppUpdateService.downloadAndInstall(
        info,
        cancelToken: token,
        onProgress: (ratio, received, total) {
          if (!mounted) return;
          setState(() {
            _progress = ratio;
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _cancelToken = null;
        });
      }
    }
  }

  String _formatMb(int bytes) {
    if (bytes <= 0) return '0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final surface = Haiwu.surface(context);
    final divider = Haiwu.divider(context);
    final accent = Haiwu.accent(context);
    final primaryText = Haiwu.textPrimary(context);
    final secondaryText = Haiwu.textSecondary(context);
    final info = _info;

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
          '关于与更新',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: primaryText,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '重新检查',
            onPressed: (_checking || _downloading) ? null : _check,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          // 1. 品牌与状态主卡片
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: divider, width: 0.6),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    'assets/app_icon.png',
                    width: 54,
                    height: 54,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 54,
                      height: 54,
                      color: Haiwu.brand.withValues(alpha: 0.14),
                      child: Icon(Icons.chat_bubble_rounded, color: accent),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '青屿 IM',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '海雾青屿 · Android 客户端',
                        style: TextStyle(fontSize: 12.5, color: secondaryText),
                      ),
                    ],
                  ),
                ),
                if (!_checking && info != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: info.hasUpdate
                          ? accent.withValues(alpha: 0.14)
                          : Haiwu.surfaceAlt(context),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      info.hasUpdate ? '有新版本' : '已是最新',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: info.hasUpdate ? accent : secondaryText,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // 2. 双栏版本对比卡（对齐 legacy version_screen）
          Row(
            children: [
              Expanded(
                child: _versionCard(
                  context,
                  label: '当前版本',
                  value: 'v${widget.currentVersion}',
                  highlight: false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _versionCard(
                  context,
                  label: '最新版本',
                  value: _checking
                      ? '检查中…'
                      : (info != null ? 'v${info.latestVersion}' : '--'),
                  highlight: info?.hasUpdate == true,
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          if (_checking)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 36),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: divider, width: 0.6),
              ),
              child: const Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: divider, width: 0.6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '检查更新失败',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: primaryText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: TextStyle(fontSize: 13, color: secondaryText),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _check,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('重试检查'),
                  ),
                ],
              ),
            )
          else if (info != null) ...[
            // 3. 更新说明卡片
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: divider, width: 0.6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '更新说明',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: primaryText,
                        ),
                      ),
                      const Spacer(),
                      if (info.publishedAt != null)
                        Text(
                          _formatDate(info.publishedAt),
                          style: TextStyle(fontSize: 12, color: secondaryText),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SelectableText(
                    info.notes,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.65,
                      color: primaryText,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // 4. App 内流式下载进度条 或 下载安装主按钮
            if (_downloading)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '正在下载 v${info.latestVersion}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: primaryText,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _totalBytes > 0
                              ? '${(_progress * 100).toStringAsFixed(0)}%'
                              : '连接中…',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _totalBytes > 0 ? _progress : null,
                        minHeight: 6,
                        backgroundColor: Haiwu.surfaceAlt(context),
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          _totalBytes > 0
                              ? '${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)}'
                              : '正在拉取安装包…',
                          style: TextStyle(fontSize: 12, color: secondaryText),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => _cancelToken?.cancel(),
                          child: const Text('取消下载'),
                        ),
                      ],
                    ),
                  ],
                ),
              )
            else
              FilledButton.icon(
                onPressed: (info.hasUpdate && info.apkDownloadUrl != null)
                    ? () => _startDownload(info)
                    : null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  disabledBackgroundColor: Haiwu.surfaceAlt(context),
                  disabledForegroundColor: secondaryText,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: Icon(
                  info.hasUpdate
                      ? Icons.system_update_rounded
                      : Icons.check_circle_outline_rounded,
                  size: 19,
                ),
                label: Text(
                  info.hasUpdate ? '更新到 v${info.latestVersion}' : '更新（已是最新版本）',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),

            const SizedBox(height: 10),

            OutlinedButton.icon(
              onPressed: () {
                final uri = Uri.tryParse(info.releaseUrl);
                if (uri != null) {
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                side: BorderSide(color: divider),
                foregroundColor: secondaryText,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('打开 Release 页面'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _versionCard(
    BuildContext context, {
    required String label,
    required String value,
    required bool highlight,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      decoration: BoxDecoration(
        color: Haiwu.surface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlight
              ? Haiwu.accent(context).withValues(alpha: 0.45)
              : Haiwu.divider(context),
          width: highlight ? 1.0 : 0.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: Haiwu.textSecondary(context)),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: highlight
                  ? Haiwu.accent(context)
                  : Haiwu.textPrimary(context),
            ),
          ),
        ],
      ),
    );
  }
}
