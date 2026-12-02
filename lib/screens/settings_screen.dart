import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/qingyu_theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.serverInfo,
    required this.session,
    required this.appVersion,
    required this.themeController,
    required this.onSwitchServer,
    required this.onLogout,
  });

  final ServerInfo serverInfo;
  final AuthSession? session;
  final String appVersion;
  final ThemeModeController themeController;
  final VoidCallback onSwitchServer;
  final Future<void> Function() onLogout;

  String _themeModeLabel(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色',
      ThemeMode.dark => '深色',
    };
  }

  Future<void> _pickThemeMode(BuildContext context) async {
    final current = themeController.value;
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
      await themeController.setMode(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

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
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.dns_outlined),
                      title: const Text('当前服务器'),
                      subtitle: Text(
                        '${serverInfo.name}（${serverInfo.host} · 协议 v${serverInfo.protocolVersion}）',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.person_outline_rounded),
                      title: const Text('当前账号 UID'),
                      subtitle: Text(session?.uid ?? '未登录'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Card(
                elevation: 0,
                color: colors.surfaceContainerLow,
                child: Column(
                  children: [
                    ValueListenableBuilder<ThemeMode>(
                      valueListenable: themeController,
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
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('应用版本'),
                      subtitle: Text('青屿 v$appVersion'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onSwitchServer();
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
                  await onLogout();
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
