import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../services/host_storage.dart';

/// 海雾青屿色板：浅色与深色两套，全部走这里取，页面里不要再写死颜色。
class Haiwu {
  const Haiwu._();

  /// 品牌主色：选中态、主按钮、下划线、回底箭头。
  static const Color brand = Color(0xFF0D7A78);

  /// 深色模式下的品牌色，提亮一档保证对比度。
  static const Color brandDark = Color(0xFF3FB3AE);

  /// 未读红点。
  static const Color unread = Color(0xFFF43F5E);

  /// Bot 徽章。
  static const Color botBg = Color(0xFFE0F2FE);
  static const Color botFg = Color(0xFF0284C7);

  /// 在线绿点。
  static const Color online = Color(0xFF22C55E);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  /// 页面画布。
  static Color canvas(BuildContext context) =>
      isDark(context) ? const Color(0xFF0F1316) : const Color(0xFFF3F5F7);

  /// 内容表面 / 卡片。
  static Color surface(BuildContext context) =>
      isDark(context) ? const Color(0xFF171C20) : const Color(0xFFFFFFFF);

  /// 次级表面 / 输入框底。
  static Color surfaceAlt(BuildContext context) =>
      isDark(context) ? const Color(0xFF232B30) : const Color(0xFFEBEEF2);

  /// 己方气泡。
  static Color mineBubble(BuildContext context) =>
      isDark(context) ? const Color(0xFF17413C) : const Color(0xFFD7F2EE);

  static Color mineText(BuildContext context) =>
      isDark(context) ? const Color(0xFFDCF5F0) : const Color(0xFF0C3837);

  /// 对方气泡。
  static Color otherBubble(BuildContext context) =>
      isDark(context) ? const Color(0xFF1E252A) : const Color(0xFFFFFFFF);

  static Color textPrimary(BuildContext context) =>
      isDark(context) ? const Color(0xFFE8EDF2) : const Color(0xFF18222F);

  static Color textSecondary(BuildContext context) =>
      isDark(context) ? const Color(0xFF94A3B0) : const Color(0xFF64748B);

  static Color divider(BuildContext context) =>
      isDark(context) ? const Color(0xFF262E34) : const Color(0xFFE6EAEF);

  /// 品牌色文字（深色模式用提亮版）。
  static Color accent(BuildContext context) =>
      isDark(context) ? brandDark : brand;

  /// 悬浮胶囊的轻投影。
  static List<BoxShadow> capsuleShadow(BuildContext context) => <BoxShadow>[
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark(context) ? 0.4 : 0.07),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ];
}

/// 青屿 Material 3 主题：跟随系统深浅色，并在 Windows 端自动启用思源黑体（NotoSansSC）。
class QingyuTheme {
  static const Color seedColor = Haiwu.brand;

  static String? get _windowsFont =>
      defaultTargetPlatform == TargetPlatform.windows ? 'NotoSansSC' : null;

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
    ).copyWith(
      primary: dark ? Haiwu.brandDark : Haiwu.brand,
      surface: dark ? const Color(0xFF171C20) : const Color(0xFFFFFFFF),
      onSurface: dark ? const Color(0xFFE8EDF2) : const Color(0xFF18222F),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor:
          dark ? const Color(0xFF0F1316) : const Color(0xFFF3F5F7),
      dividerTheme: DividerThemeData(
        color: dark ? const Color(0xFF262E34) : const Color(0xFFE6EAEF),
        thickness: 0.5,
        space: 0.5,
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
