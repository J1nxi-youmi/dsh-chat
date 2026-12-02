import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../services/host_storage.dart';

/// 青屿 Material 3 主题：跟随系统深浅色，并在 Windows 端自动启用思源黑体（NotoSansSC）。
class QingyuTheme {
  static const Color seedColor = Color(0xFF0E7C7B);

  static String? get _windowsFont =>
      defaultTargetPlatform == TargetPlatform.windows ? 'NotoSansSC' : null;

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: brightness,
      ),
    );
    final font = _windowsFont;
    if (font == null) return base;
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: font),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: font),
    );
  }
}

class ThemeModeController extends ValueNotifier<ThemeMode> {
  ThemeModeController(this._storage) : super(ThemeMode.system);

  final HostAuthStorage _storage;

  Future<void> load() async {
    value = await _storage.loadThemeMode();
  }

  Future<void> setMode(ThemeMode mode) async {
    value = mode;
    await _storage.saveThemeMode(mode);
  }
}
