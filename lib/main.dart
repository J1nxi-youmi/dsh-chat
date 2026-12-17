import 'dart:async';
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
import 'services/handshake_service.dart';
import 'services/host_local_cache.dart';
import 'services/host_storage.dart';
import 'theme/qingyu_theme.dart';
import 'widgets/user_avatar.dart';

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

  // 冷启动秒进：在 runApp 前先读取上次已保存的服务器信息、登录凭证与本地会话/头像缓存。
  await AvatarDiskCache.init();
  final initialServerInfo = await storage.loadLastServerInfo();
  final initialLastServerUrl = await storage.loadLastServerUrl();
  final initialAuth = initialServerInfo != null
      ? await storage.loadAuth(initialServerInfo.host)
      : null;
  if (initialServerInfo != null && initialAuth != null) {
    await HostLocalCache(initialServerInfo.host)
        .loadCachedConversations(initialAuth.uid);
  }

  runApp(
    QingyuApp(
      storage: storage,
      themeController: themeController,
      initialServerInfo: initialServerInfo,
      initialAuth: initialAuth,
      initialLastServerUrl: initialLastServerUrl,
    ),
  );
}

class QingyuApp extends StatelessWidget {
  const QingyuApp({
    super.key,
    required this.storage,
    required this.themeController,
    this.initialServerInfo,
    this.initialAuth,
    this.initialLastServerUrl,
  });

  final HostAuthStorage storage;
  final ThemeModeController themeController;
  final ServerInfo? initialServerInfo;
  final StoredHostAuth? initialAuth;
  final String? initialLastServerUrl;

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
          initialServerInfo: initialServerInfo,
          initialAuth: initialAuth,
          initialLastServerUrl: initialLastServerUrl,
        ),
      ),
    );
  }
}

enum _AppStage {
  booting,
  handshake,
  login,
  home,
}

class _QingyuRootShell extends StatefulWidget {
  const _QingyuRootShell({
    required this.storage,
    required this.themeController,
    this.initialServerInfo,
    this.initialAuth,
    this.initialLastServerUrl,
  });

  final HostAuthStorage storage;
  final ThemeModeController themeController;
  final ServerInfo? initialServerInfo;
  final StoredHostAuth? initialAuth;
  final String? initialLastServerUrl;

  @override
  State<_QingyuRootShell> createState() => _QingyuRootShellState();
}

class _QingyuRootShellState extends State<_QingyuRootShell> {
  _AppStage _stage = _AppStage.handshake;
  QingyuBackend? _backend;
  String? _loginNotice;

  @override
  void initState() {
    super.initState();
    final serverInfo = widget.initialServerInfo;
    final auth = widget.initialAuth;
    final lastUrl = widget.initialLastServerUrl?.trim() ?? '';

    if (serverInfo != null && auth != null) {
      // 命中完整本地快照：直接以 HomeShell 为首帧，零登录页闪烁。
      final backend = HttpQingyuBackend(serverInfo: serverInfo);
      _backend = backend;
      _stage = _AppStage.home;
      unawaited(_restoreAndVerify(backend, auth));
    } else if (serverInfo != null) {
      // 上次主动退出了登录，但服务器已知：直达登录页。
      _backend = HttpQingyuBackend(serverInfo: serverInfo);
      _stage = _AppStage.login;
    } else if (lastUrl.isNotEmpty) {
      // 兼容旧版本升级后的首次冷启动：仅有 lastServerUrl 时自动静默握手并恢复会话。
      _stage = _AppStage.booting;
      unawaited(_autoConnectLegacyServer(lastUrl));
    } else {
      _stage = _AppStage.handshake;
    }
  }

  @override
  void dispose() {
    _backend?.dispose();
    super.dispose();
  }

  void _replaceBackend(QingyuBackend? next) {
    _backend?.dispose();
    _backend = next;
  }

  Future<void> _restoreAndVerify(
    QingyuBackend backend,
    StoredHostAuth auth,
  ) async {
    final session = AuthSession(
      host: backend.serverInfo.host,
      uid: auth.uid,
      token: auth.token,
      displayName: auth.displayName ?? auth.uid,
      avatarUrl: auth.avatarUrl,
    );
    try {
      await backend.restoreSession(session);
      final latest = backend.currentProfile;
      if (latest != null) {
        unawaited(
          widget.storage.saveAuth(
            host: backend.serverInfo.host,
            uid: auth.uid,
            token: auth.token,
            displayName: latest.displayName,
            avatarUrl: latest.avatarUrl,
          ),
        );
      }
    } on UnauthorizedException catch (e) {
      if (!mounted || _backend != backend) return;
      HostLocalCache.clearMemoryCache();
      ChatPane.clearOutboxCache();
      await widget.storage.clearAuth(backend.serverInfo.host);
      if (!mounted || _backend != backend) return;
      setState(() {
        _loginNotice = e.message;
        _stage = _AppStage.login;
      });
    }
  }

  Future<void> _autoConnectLegacyServer(String url) async {
    final service = HandshakeService();
    try {
      final serverInfo = await service.handshake(url);
      await widget.storage.saveLastServerInfo(serverInfo);
      final auth = await widget.storage.loadAuth(serverInfo.host);
      if (!mounted) return;
      final backend = HttpQingyuBackend(serverInfo: serverInfo);
      if (auth != null) {
        unawaited(_restoreAndVerify(backend, auth));
        setState(() {
          _replaceBackend(backend);
          _loginNotice = null;
          _stage = _AppStage.home;
        });
      } else {
        setState(() {
          _replaceBackend(backend);
          _loginNotice = null;
          _stage = _AppStage.login;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _stage = _AppStage.handshake);
    } finally {
      service.dispose();
    }
  }

  Future<void> _handleHandshakeSuccess(ServerInfo serverInfo) async {
    await widget.storage.saveLastServerInfo(serverInfo);
    final auth = await widget.storage.loadAuth(serverInfo.host);
    if (!mounted) return;
    final backend = HttpQingyuBackend(serverInfo: serverInfo);
    if (auth != null) {
      unawaited(_restoreAndVerify(backend, auth));
      setState(() {
        _replaceBackend(backend);
        _loginNotice = null;
        _stage = _AppStage.home;
      });
      return;
    }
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

  Widget _buildBootSplash(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.asset(
                'assets/app_icon.png',
                width: 68,
                height: 68,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 68,
                  height: 68,
                  color: colors.primaryContainer,
                  child: Icon(
                    Icons.forum_rounded,
                    size: 34,
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: colors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (_stage) {
      _AppStage.booting => _buildBootSplash(context),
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
