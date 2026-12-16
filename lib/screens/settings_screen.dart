import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backend/qingyu_backend.dart';
import '../services/update_service.dart';
import '../theme/qingyu_theme.dart';
import '../widgets/change_password_dialog.dart';
import '../widgets/haiwu_atoms.dart';
import '../widgets/profile_dialog.dart';
import '../widgets/user_avatar.dart';
import 'admin_manage_screens.dart';

/// 「我的」页：底部一级 Tab，圆角白卡单行分组，右侧只放当前状态值。
class MyView extends StatefulWidget {
  const MyView({
    super.key,
    required this.backend,
    required this.appVersion,
    required this.themeController,
    required this.onSwitchServer,
    required this.onLogout,
    required this.onPasswordChanged,
    this.showTitle = true,
  });

  final QingyuBackend backend;
  final String appVersion;
  final ThemeModeController themeController;
  final VoidCallback onSwitchServer;
  final Future<void> Function() onLogout;
  final Future<void> Function() onPasswordChanged;
  final bool showTitle;

  @override
  State<MyView> createState() => _MyViewState();
}

class _MyViewState extends State<MyView> {
  StreamSubscription<void>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.backend.updates.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(AppUpdateService.checkSilently(widget.appVersion));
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

  Future<void> _pickThemeMode() async {
    final current = widget.themeController.value;
    final selected = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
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
      ),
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
    }
  }

  Future<void> _openChangePasswordDialog() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => ChangePasswordDialog(backend: widget.backend),
    );
    if (changed == true && mounted) {
      await widget.onPasswordChanged();
    }
  }

  void _push(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = widget.backend.currentSession;
    final profile = widget.backend.currentProfile;
    final server = widget.backend.serverInfo;
    final displayName =
        profile?.displayName ?? session?.displayName ?? session?.uid ?? '未登录';
    final avatarUrl = widget.backend.resolveMediaUrl(
      profile?.avatarUrl ?? session?.avatarUrl,
    );
    final isAdmin =
        (profile?.uid ?? session?.uid) == '10001' && profile?.role == 'admin';

    return Column(
      children: [
        if (widget.showTitle)
          SafeArea(
            bottom: false,
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '我的',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: Haiwu.textPrimary(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 110),
            children: [
              _profileCard(context, theme, displayName, avatarUrl, session?.uid),
              const SizedBox(height: 12),
              SectionCard(
                children: [
                  SettingsRow(
                    icon: Icons.dns_outlined,
                    title: '当前服务器',
                    value: server.name,
                  ),
                  SettingsRow(
                    icon: Icons.lock_reset_rounded,
                    title: '修改密码',
                    onTap: _openChangePasswordDialog,
                  ),
                  SettingsRow(
                    icon: Icons.devices_rounded,
                    title: '登录设备管理',
                    onTap: () => _push(
                      DevicesManageScreen(backend: widget.backend),
                    ),
                  ),
                ],
              ),
              if (isAdmin) ...[
                const SizedBox(height: 12),
                SectionCard(
                  children: [
                    SettingsRow(
                      icon: Icons.vpn_key_outlined,
                      title: '邀请码管理',
                      onTap: () => _push(
                        InvitesManageScreen(backend: widget.backend),
                      ),
                    ),
                    SettingsRow(
                      icon: Icons.smart_toy_outlined,
                      title: 'Bot 账号管理',
                      onTap: () => _push(
                        BotsManageScreen(backend: widget.backend),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              SectionCard(
                children: [
                  ValueListenableBuilder<ThemeMode>(
                    valueListenable: widget.themeController,
                    builder: (context, mode, _) => SettingsRow(
                      icon: Icons.palette_outlined,
                      title: '界面外观',
                      value: _themeModeLabel(mode),
                      onTap: _pickThemeMode,
                    ),
                  ),
                  ValueListenableBuilder<AppUpdateInfo?>(
                    valueListenable: AppUpdateService.latestInfo,
                    builder: (context, updateInfo, _) {
                      final hasNew = updateInfo?.hasUpdate == true;
                      return SettingsRow(
                        icon: Icons.system_update_outlined,
                        title: '关于与更新',
                        value: hasNew ? null : 'v${widget.appVersion}',
                        trailing: hasNew
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Haiwu.unread,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '发现新版 v${updateInfo!.latestVersion}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Haiwu.unread,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 18,
                                    color: Haiwu.textSecondary(context),
                                  ),
                                ],
                              )
                            : null,
                        onTap: () => _push(
                          AppUpdateScreen(currentVersion: widget.appVersion),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SectionCard(
                children: [
                  SettingsRow(
                    icon: Icons.swap_horiz_rounded,
                    title: '切换服务器',
                    onTap: widget.onSwitchServer,
                  ),
                  SettingsRow(
                    icon: Icons.logout_rounded,
                    title: '退出登录',
                    danger: true,
                    onTap: () async {
                      await widget.onLogout();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Center(
                child: Text(
                  '青屿 IM · 海雾青屿',
                  style: TextStyle(
                    fontSize: 11,
                    color: Haiwu.textSecondary(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _profileCard(
    BuildContext context,
    ThemeData theme,
    String displayName,
    String? avatarUrl,
    String? uid,
  ) {
    final uidText = uid ?? '-';
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: _openProfileDialog,
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
        decoration: BoxDecoration(
          color: Haiwu.surface(context),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            QingyuAvatar(imageUrl: avatarUrl, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Haiwu.textPrimary(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  InkWell(
                    onTap: () async {
                      await Clipboard.setData(ClipboardData(text: uidText));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('UID 已复制')),
                      );
                    },
                    child: Text(
                      'UID: $uidText',
                      style: TextStyle(
                        fontSize: 12,
                        color: Haiwu.textSecondary(context),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: Haiwu.textSecondary(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// 桌面端从旧入口打开设置时用的壳（手机端不再用它，改走「我的」Tab）。
class SettingsScreen extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: MyView(
            backend: backend,
            appVersion: appVersion,
            themeController: themeController,
            onSwitchServer: onSwitchServer,
            onLogout: onLogout,
            onPasswordChanged: onPasswordChanged,
            showTitle: false,
          ),
        ),
      ),
    );
  }
}
