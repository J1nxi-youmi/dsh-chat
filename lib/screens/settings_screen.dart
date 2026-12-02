import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/change_password_dialog.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/user_avatar.dart';
import 'admin_manage_screens.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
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
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  StreamSubscription<void>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.backend.updates.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  String _themeModeLabel(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色',
      ThemeMode.dark => '深色',
    };
  }

  Future<void> _pickThemeMode(BuildContext context) async {
    final current = widget.themeController.value;
    final selected = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in ThemeMode.values)
                ListTile(
                  leading: Icon(
                    switch (mode) {
                      ThemeMode.system => Icons.brightness_auto_rounded,
                      ThemeMode.light => Icons.light_mode_rounded,
                      ThemeMode.dark => Icons.dark_mode_rounded,
                    },
                  ),
                  title: Text(_themeModeLabel(mode)),
                  trailing: mode == current
                      ? Icon(
                          Icons.check_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.of(context).pop(mode),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selected != null) {
      await widget.themeController.setMode(selected);
    }
  }

  Future<void> _openProfileDialog() async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (_) => ProfileDialog(backend: widget.backend),
    );
    if (updated == true && mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('个人资料已更新')),
      );
    }
  }

  Future<void> _openChangePasswordDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => ChangePasswordDialog(backend: widget.backend),
    );
    if (changed == true && mounted) {
      Navigator.of(context).pop();
      await widget.onPasswordChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final serverInfo = widget.backend.serverInfo;
    final session = widget.backend.currentSession;
    final profile = widget.backend.currentProfile;
    final displayName =
        profile?.displayName ?? session?.displayName ?? session?.uid ?? '未登录';
    final avatarUrl = widget.backend.resolveMediaUrl(
      profile?.avatarUrl ?? session?.avatarUrl,
    );

    final isAdmin =
        (profile?.uid ?? session?.uid) == '10001' && profile?.role == 'admin';

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  leading: QingyuAvatar(imageUrl: avatarUrl, size: 50),
                  title: Text(
                    displayName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text('UID: ${session?.uid ?? '-'} · 点击编辑昵称与头像'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _openProfileDialog,
                ),
              ),
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: const Text('当前服务器'),
                      subtitle: Text(
                        '${serverInfo.name}（协议 ${serverInfo.protocolVersion}）',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.lock_reset_rounded),
                      title: const Text('修改密码'),
                      subtitle: const Text('修改当前服务器账号的登录密码'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _openChangePasswordDialog,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.devices_rounded),
                      title: const Text('登录设备管理'),
                      subtitle: const Text('查看已登录设备或单独吊销'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                DevicesManageScreen(backend: widget.backend),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              if (isAdmin) ...[
                const SizedBox(height: 14),
                Card(
                  elevation: 0,
                  color: colors.surfaceContainerLow,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.vpn_key_outlined),
                        title: const Text('邀请码管理'),
                        subtitle: const Text('生成、复制与作废注册邀请码'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  InvitesManageScreen(backend: widget.backend),
                            ),
                          );
                        },
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.smart_toy_outlined),
                        title: const Text('Bot 账号管理'),
                        subtitle: const Text('创建 Bot、改名、换头像与签发 Token'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  BotsManageScreen(backend: widget.backend),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: Column(
                  children: [
                    ValueListenableBuilder<ThemeMode>(
                      valueListenable: widget.themeController,
                      builder: (context, mode, _) => ListTile(
                        leading: const Icon(Icons.palette_outlined),
                        title: const Text('界面外观'),
                        subtitle: Text(_themeModeLabel(mode)),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _pickThemeMode(context),
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.system_update_outlined),
                      title: const Text('关于与更新'),
                      subtitle: Text('青屿 v${widget.appVersion} · 点击检查新版'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AppUpdateScreen(
                              currentVersion: widget.appVersion,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onSwitchServer();
                },
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('切换服务器'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: () async {
                  Navigator.of(context).pop();
                  await widget.onLogout();
                },
                icon: Icon(Icons.logout_rounded, color: colors.error),
                label: Text(
                  '退出当前账号',
                  style: TextStyle(color: colors.error),
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
