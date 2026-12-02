import 'package:flutter/material.dart';

import 'backend/http_qingyu_backend.dart';
import 'backend/mock_qingyu_backend.dart';
import 'backend/qingyu_backend.dart';
import 'models/models.dart';
import 'screens/conversation_list_screen.dart';
import 'screens/handshake_screen.dart';
import 'screens/login_screen.dart';
import 'services/host_storage.dart';

const String kDefaultServerUrl = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: '',
);

void main() {
  runApp(const QingyuApp());
}

class QingyuApp extends StatelessWidget {
  const QingyuApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF0E7C7B);

    return MaterialApp(
      title: '青屿 Qingyu IM',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
      ),
      home: const _QingyuRootShell(),
    );
  }
}

enum _AppStage {
  handshake,
  login,
  conversations,
}

class _QingyuRootShell extends StatefulWidget {
  const _QingyuRootShell();

  @override
  State<_QingyuRootShell> createState() => _QingyuRootShellState();
}

class _QingyuRootShellState extends State<_QingyuRootShell> {
  final HostAuthStorage _storage = HostAuthStorage();

  _AppStage _stage = _AppStage.handshake;
  QingyuBackend? _backend;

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
      _stage = _AppStage.login;
    });
  }

  Future<void> _handleEnterMockMode() async {
    final mockBackend = MockQingyuBackend();
    await mockBackend.login(
      uid: MockQingyuBackend.defaultMockUid,
      password: '',
    );
    if (!mounted) {
      mockBackend.dispose();
      return;
    }
    setState(() {
      _replaceBackend(mockBackend);
      _stage = _AppStage.conversations;
    });
  }

  void _handleLoginSuccess(AuthSession session) {
    setState(() {
      _stage = _AppStage.conversations;
    });
  }

  void _handleSwitchServer() {
    setState(() {
      _replaceBackend(null);
      _stage = _AppStage.handshake;
    });
  }

  Future<void> _handleLogout() async {
    final backend = _backend;
    if (backend == null) return;
    await backend.logout();
    if (!backend.serverInfo.isMock) {
      await _storage.clearAuth(backend.serverInfo.host);
    }
    if (!mounted) return;
    setState(() {
      _stage = backend.serverInfo.isMock ? _AppStage.handshake : _AppStage.login;
      if (backend.serverInfo.isMock) {
        _replaceBackend(null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_stage) {
      case _AppStage.handshake:
        return HandshakeScreen(
          defaultServerUrl: kDefaultServerUrl,
          storage: _storage,
          onHandshakeSuccess: _handleHandshakeSuccess,
          onEnterMockMode: _handleEnterMockMode,
        );
      case _AppStage.login:
        return LoginScreen(
          backend: _backend!,
          storage: _storage,
          onLoginSuccess: _handleLoginSuccess,
          onSwitchServer: _handleSwitchServer,
        );
      case _AppStage.conversations:
        return ConversationListScreen(
          backend: _backend!,
          onSwitchServer: _handleSwitchServer,
          onLogout: _handleLogout,
        );
    }
  }
}
