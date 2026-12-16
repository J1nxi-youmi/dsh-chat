import 'package:flutter/material.dart';

import '../backend/qingyu_backend.dart';
import '../models/models.dart';
import '../services/host_storage.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.backend,
    required this.storage,
    required this.onLoginSuccess,
    required this.onSwitchServer,
    this.noticeMessage,
  });

  final QingyuBackend backend;
  final HostAuthStorage storage;
  final ValueChanged<AuthSession> onLoginSuccess;
  final VoidCallback onSwitchServer;
  final String? noticeMessage;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _uidController = TextEditingController();
  final TextEditingController _nicknameController = TextEditingController();
  final TextEditingController _inviteController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isRegisterMode = false;
  bool _obscurePassword = true;
  bool _submitting = false;
  String? _errorText;
  StoredHostAuth? _cachedAuth;

  ServerInfo get _server => widget.backend.serverInfo;
  bool get _canRegister =>
      _server.registerMode == 'invite' || _server.registerMode == 'open';

  @override
  void initState() {
    super.initState();
    _loadHostCachedAuth();
    final notice = widget.noticeMessage;
    if (notice != null && notice.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(notice)),
        );
      });
    }
  }

  Future<void> _loadHostCachedAuth() async {
    final stored = await widget.storage.loadAuth(_server.host);
    if (!mounted) return;
    if (stored != null) {
      setState(() {
        _cachedAuth = stored;
        if (_uidController.text.isEmpty) {
          _uidController.text = stored.uid;
        }
      });
    }
  }

  @override
  void dispose() {
    _uidController.dispose();
    _nicknameController.dispose();
    _inviteController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _passwordController.text;

    if (!_isRegisterMode) {
      final uid = _uidController.text.trim();
      if (uid.isEmpty || password.isEmpty) {
        setState(() => _errorText = '请输入 UID 和密码');
        return;
      }

      setState(() {
        _submitting = true;
        _errorText = null;
      });

      try {
        final session = await widget.backend.login(uid: uid, password: password);
        await widget.storage.saveAuth(
          host: _server.host,
          uid: session.uid,
          token: session.token,
          displayName: session.displayName,
          avatarUrl: session.avatarUrl,
        );
        if (!mounted) return;
        widget.onLoginSuccess(session);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      } finally {
        if (mounted) {
          setState(() => _submitting = false);
        }
      }
      return;
    }

    // 注册流程
    final nickname = _nicknameController.text.trim();
    final inviteCode = _inviteController.text.trim();
    if (nickname.isEmpty) {
      setState(() => _errorText = '请输入昵称');
      return;
    }
    if (password.length < 6) {
      setState(() => _errorText = '密码长度至少为 6 位');
      return;
    }
    if (_server.registerMode == 'invite' && inviteCode.isEmpty) {
      setState(() => _errorText = '当前服务器需要填写邀请码');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    try {
      final session = await widget.backend.register(
        nickname: nickname,
        password: password,
        inviteCode: inviteCode.isEmpty ? null : inviteCode,
      );
      await widget.storage.saveAuth(
        host: _server.host,
        uid: session.uid,
        token: session.token,
        displayName: session.displayName,
        avatarUrl: session.avatarUrl,
      );
      if (!mounted) return;
      widget.onLoginSuccess(session);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _restoreCachedSession() async {
    final cached = _cachedAuth;
    if (cached == null) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final session = AuthSession(
        host: _server.host,
        uid: cached.uid,
        token: cached.token,
        displayName: cached.displayName ?? cached.uid,
        avatarUrl: cached.avatarUrl,
      );
      await widget.backend.restoreSession(session);
      if (!mounted) return;
      widget.onLoginSuccess(session);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorText = '恢复本地凭证失败，请重新输入密码登录');
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 28,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Card(
                          elevation: 0,
                          color: colors.surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: colors.primaryContainer,
                                  foregroundColor: colors.onPrimaryContainer,
                                  child: const Icon(Icons.dns_outlined),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _server.name,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '协议 ${_server.protocolVersion}',
                                        style: theme.textTheme.bodySmall?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (_canRegister) ...[
                          SegmentedButton<bool>(
                            segments: <ButtonSegment<bool>>[
                              const ButtonSegment<bool>(
                                value: false,
                                label: Text('登录'),
                                icon: Icon(Icons.login),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                label: Text(_server.registerMode == 'invite'
                                    ? '邀请码注册'
                                    : '注册'),
                                icon: const Icon(Icons.person_add_outlined),
                              ),
                            ],
                            selected: <bool>{_isRegisterMode},
                            onSelectionChanged: _submitting
                                ? null
                                : (set) {
                                    setState(() {
                                      _isRegisterMode = set.first;
                                      _errorText = null;
                                    });
                                  },
                          ),
                          const SizedBox(height: 18),
                        ],
                        if (!_isRegisterMode) ...[
                          TextField(
                            controller: _uidController,
                            enabled: !_submitting,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: '账号（UID）',
                              hintText: '例如：10001',
                              prefixIcon: Icon(Icons.badge_outlined),
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ] else ...[
                          TextField(
                            controller: _nicknameController,
                            enabled: !_submitting,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: '昵称',
                              hintText: '请输入显示昵称',
                              prefixIcon: Icon(Icons.person_outline),
                              border: OutlineInputBorder(),
                            ),
                          ),
                          if (_server.registerMode == 'invite') ...[
                            const SizedBox(height: 14),
                            TextField(
                              controller: _inviteController,
                              enabled: !_submitting,
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                labelText: '邀请码',
                                hintText: '管理员签发的邀请码',
                                prefixIcon: Icon(Icons.vpn_key_outlined),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                        ],
                        const SizedBox(height: 14),
                        TextField(
                          controller: _passwordController,
                          enabled: !_submitting,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: '密码',
                            hintText: _isRegisterMode ? '至少 6 位密码' : '请输入密码',
                            prefixIcon: const Icon(Icons.lock_outline),
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              onPressed: () {
                                setState(() {
                                  _obscurePassword = !_obscurePassword;
                                });
                              },
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: _submitting ? null : _submit,
                          icon: _submitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(_isRegisterMode
                                  ? Icons.person_add
                                  : Icons.login),
                          label: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              _submitting
                                  ? (_isRegisterMode ? '正在注册...' : '正在登录...')
                                  : (_isRegisterMode ? '注册并登录' : '登录'),
                            ),
                          ),
                        ),
                        if (!_isRegisterMode && _cachedAuth != null) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed:
                                _submitting ? null : _restoreCachedSession,
                            icon: const Icon(Icons.history),
                            label: Text('使用已保存凭证登录（UID: ${_cachedAuth!.uid}）'),
                          ),
                        ],
                        if (_errorText != null) ...[
                          const SizedBox(height: 14),
                          Card(
                            elevation: 0,
                            color: colors.errorContainer,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Text(
                                _errorText!,
                                style: TextStyle(color: colors.onErrorContainer),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: TextButton.icon(
                onPressed: _submitting ? null : widget.onSwitchServer,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('切换服务器'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
