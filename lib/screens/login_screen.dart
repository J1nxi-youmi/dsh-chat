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
  final TextEditingController _passwordController = TextEditingController();

  bool _obscurePassword = true;
  bool _submitting = false;
  String? _errorText;
  StoredHostAuth? _cachedAuth;

  ServerInfo get _server => widget.backend.serverInfo;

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
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitLogin() async {
    final uid = _uidController.text.trim();
    final password = _passwordController.text;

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
        displayName: cached.uid,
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
                                  child: const Icon(Icons.cloud_done_outlined),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _server.name,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_server.host} · 协议 v${_server.protocolVersion}',
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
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
                        const SizedBox(height: 24),
                        TextField(
                          controller: _uidController,
                          enabled: !_submitting,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'UID',
                            hintText: '输入你的账号 UID',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _passwordController,
                          enabled: !_submitting,
                          obscureText: _obscurePassword,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submitLogin(),
                          decoration: InputDecoration(
                            labelText: '密码',
                            hintText: '输入登录密码',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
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
                              tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '账号仅在该服务器本地有效，凭证已按服务器域名隔离存储',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _submitting ? null : _submitLogin,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          child: _submitting
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onPrimary,
                                  ),
                                )
                              : const Text('登录'),
                        ),
                        if (_cachedAuth != null) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed:
                                _submitting ? null : _restoreCachedSession,
                            icon: const Icon(Icons.key_outlined),
                            label: Text('使用本机缓存凭证继续（UID: ${_cachedAuth!.uid}）'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                            ),
                          ),
                        ],
                        if (_errorText != null) ...[
                          const SizedBox(height: 16),
                          Text(
                            _errorText!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.error,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: TextButton.icon(
                onPressed: _submitting ? null : widget.onSwitchServer,
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('切换服务器'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
