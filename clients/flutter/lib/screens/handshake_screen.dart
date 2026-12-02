import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/handshake_service.dart';
import '../services/host_storage.dart';

class HandshakeScreen extends StatefulWidget {
  const HandshakeScreen({
    super.key,
    required this.defaultServerUrl,
    required this.storage,
    required this.onHandshakeSuccess,
    required this.onEnterMockMode,
  });

  final String defaultServerUrl;
  final HostAuthStorage storage;
  final ValueChanged<ServerInfo> onHandshakeSuccess;
  final VoidCallback onEnterMockMode;

  @override
  State<HandshakeScreen> createState() => _HandshakeScreenState();
}

class _HandshakeScreenState extends State<HandshakeScreen> {
  final TextEditingController _domainController = TextEditingController();
  final HandshakeService _handshakeService = HandshakeService();

  bool _connecting = false;
  HandshakeException? _error;

  @override
  void initState() {
    super.initState();
    _initDefaultServer();
  }

  Future<void> _initDefaultServer() async {
    final lastSaved = await widget.storage.loadLastServerUrl();
    if (!mounted) return;
    if (lastSaved != null && lastSaved.isNotEmpty) {
      _domainController.text = lastSaved;
    } else if (widget.defaultServerUrl.trim().isNotEmpty) {
      _domainController.text = widget.defaultServerUrl.trim();
    }
  }

  @override
  void dispose() {
    _domainController.dispose();
    _handshakeService.dispose();
    super.dispose();
  }

  Future<void> _submitHandshake() async {
    final input = _domainController.text.trim();
    setState(() {
      _connecting = true;
      _error = null;
    });

    try {
      final serverInfo = await _handshakeService.handshake(input);
      await widget.storage.saveLastServerUrl(input);
      if (!mounted) return;
      widget.onHandshakeSuccess(serverInfo);
    } on HandshakeException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = HandshakeException(
          kind: HandshakeErrorKind.cannotConnect,
          message: '连接过程中发生未知错误',
          detail: e.toString(),
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _connecting = false;
        });
      }
    }
  }

  String _errorTitle(HandshakeErrorKind kind) {
    switch (kind) {
      case HandshakeErrorKind.cannotConnect:
        return '连不上服务器';
      case HandshakeErrorKind.notQingyuServer:
        return '不是青屿服务器';
      case HandshakeErrorKind.versionMismatch:
        return '版本不匹配';
    }
  }

  IconData _errorIcon(HandshakeErrorKind kind) {
    switch (kind) {
      case HandshakeErrorKind.cannotConnect:
        return Icons.wifi_off_rounded;
      case HandshakeErrorKind.notQingyuServer:
        return Icons.gpp_bad_outlined;
      case HandshakeErrorKind.versionMismatch:
        return Icons.system_update_alt_rounded;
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
                    vertical: 32,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Icon(
                              Icons.forum_rounded,
                              size: 36,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '青屿 Qingyu IM',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Flutter 客户端预览版 · 连接你的自托管服务器',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 32),
                        TextField(
                          controller: _domainController,
                          enabled: !_connecting,
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.go,
                          onSubmitted: (_) => _submitHandshake(),
                          decoration: InputDecoration(
                            labelText: '服务器域名',
                            hintText: '例如：chat.example.com',
                            prefixIcon: const Icon(Icons.dns_outlined),
                            border: const OutlineInputBorder(),
                            helperText: kDebugMode
                                ? '自动补全 https://（Debug 模式已放行 localhost / 127.0.0.1）'
                                : '自动补全 https://，将请求 GET /api/handshake（5 秒超时）',
                            helperMaxLines: 2,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _connecting ? null : _submitHandshake,
                          icon: _connecting
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onPrimary,
                                  ),
                                )
                              : const Icon(Icons.arrow_forward_rounded),
                          label: Text(_connecting ? '正在握手校验...' : '连接服务器'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 20),
                          Card(
                            color: colors.errorContainer,
                            elevation: 0,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    _errorIcon(_error!.kind),
                                    color: colors.onErrorContainer,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _errorTitle(_error!.kind),
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            color: colors.onErrorContainer,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _error!.message,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: colors.onErrorContainer,
                                          ),
                                        ),
                                        if (_error!.detail != null &&
                                            _error!.detail!.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            _error!.detail!,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: colors.onErrorContainer,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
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
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: TextButton.icon(
                onPressed: _connecting ? null : widget.onEnterMockMode,
                icon: const Icon(Icons.science_outlined),
                label: const Text('暂无服务器？进入本地模拟体验'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
