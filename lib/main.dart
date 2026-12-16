import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'backend/http_qingyu_backend.dart';
import 'backend/qingyu_backend.dart';
import 'models/models.dart';
import 'screens/chat_screen.dart';
import 'screens/handshake_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/host_local_cache.dart';
import 'services/host_storage.dart';
import 'theme/qingyu_theme.dart';

const String kDefaultServerUrl = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: '',
);

const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '1.2.2',
);

bool get _isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_isDesktopPlatform) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(980, 660),
      minimumSize: Size(780, 560),
      center: true,
      title: '青屿',
      titleBarStyle: TitleBarStyle.normal,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final storage = HostAuthStorage();
  final themeController = ThemeModeController(storage);
  await themeController.load();

  runApp(
    QingyuApp(
      storage: storage,
      themeController: themeController,
    ),
  );
}

class QingyuApp extends StatelessWidget {
  const QingyuApp({
    super.key,
    required this.storage,
    required this.themeController,
  });

  final HostAuthStorage storage;
  final ThemeModeController themeController;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeController,
      builder: (context, mode, _) => MaterialApp(
        title: '青屿',
        debugShowCheckedModeBanner: false,
        themeMode: mode,
        theme: QingyuTheme.light(),
        darkTheme: QingyuTheme.dark(),
        home: _QingyuRootShell(
          storage: storage,
          themeController: themeController,
        ),
      ),
    );
  }
}

enum _AppStage {
  handshake,
  login,
  home,
}

class _QingyuRootShell extends StatefulWidget {
  const _QingyuRootShell({
    required this.storage,
    required this.themeController,
  });

  final HostAuthStorage storage;
  final ThemeModeController themeController;

  @override
  State<_QingyuRootShell> createState() => _QingyuRootShellState();
}

class _QingyuRootShellState extends State<_QingyuRootShell> {
  _AppStage _stage = _AppStage.handshake;
  QingyuBackend? _backend;
  String? _loginNotice;

  @override
  void dispose() {
    _backend?.dispose();
    super.dispose();
  }

  void _replaceBackend(QingyuBackend? next) {
    _backend?.dispose();
    _backend = next;
  }

  void _handleHandshakeSuccess(ServerInfo serverInfo) {
    final backend = HttpQingyuBackend(serverInfo: serverInfo);
    setState(() {
      _replaceBackend(backend);
      _loginNotice = null;
      _stage = _AppStage.login;
    });
  }

  void _handleLoginSuccess(AuthSession session) {
    setState(() {
      _loginNotice = null;
      _stage = _AppStage.home;
    });
  }

  void _handleSwitchServer() {
    HostLocalCache.clearMemoryCache();
    ChatPane.clearOutboxCache();
    setState(() {
      _replaceBackend(null);
      _loginNotice = null;
      _stage = _AppStage.handshake;
    });
  }

  Future<void> _handleLogout() async {
    final backend = _backend;
    if (backend == null) return;
    await backend.logout();
    HostLocalCache.clearMemoryCache();
    ChatPane.clearOutboxCache();
    await widget.storage.clearAuth(backend.serverInfo.host);
    if (!mounted) return;
    setState(() {
      _loginNotice = null;
      _stage = _AppStage.login;
    });
  }

  Future<void> _handlePasswordChanged() async {
    final backend = _backend;
    if (backend == null) return;
    HostLocalCache.clearMemoryCache();
    ChatPane.clearOutboxCache();
    await widget.storage.clearAuth(backend.serverInfo.host);
    if (!mounted) return;
    setState(() {
      _loginNotice = '密码已修改，请重新登录';
      _stage = _AppStage.login;
    });
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _AppStage.handshake => HandshakeScreen(
          defaultServerUrl: kDefaultServerUrl,
          storage: widget.storage,
          onHandshakeSuccess: _handleHandshakeSuccess,
        ),
      _AppStage.login => LoginScreen(
          key: ValueKey<String>(
            '${_backend!.serverInfo.host}_${_loginNotice ?? ''}',
          ),
          backend: _backend!,
          storage: widget.storage,
          onLoginSuccess: _handleLoginSuccess,
          onSwitchServer: _handleSwitchServer,
          noticeMessage: _loginNotice,
        ),
      _AppStage.home => HomeShell(
          backend: _backend!,
          appVersion: kAppVersion,
          themeController: widget.themeController,
          onSwitchServer: _handleSwitchServer,
          onLogout: _handleLogout,
          onPasswordChanged: _handlePasswordChanged,
        ),
    };
  }
}
