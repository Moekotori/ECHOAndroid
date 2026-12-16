import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'theme_decor.dart';
import 'theme_preset_catalog.dart';

/// 主题分组，与 PC 端「主题配色」画廊的分类一致。
enum ThemeFamily { gradient, clean, soft, paper, night, studio, expressive }

/// PC 端主题预设某一侧（浅色或深色）解析后的颜色，原样取自 GPUI 的调色板。
class ThemeTone {
  const ThemeTone({
    required this.background,
    required this.surface,
    required this.hover,
    required this.border,
    required this.text,
    required this.muted,
    required this.accent,
    required this.selected,
    this.heading,
    this.wash,
    this.decor,
  });

  final int background, surface, hover, border, text, muted, accent, selected;
  final int? heading;

  /// PC 端的页面底纹（渐变主题、和纸的角落晕染、深色柔和主题的上下渐变）。
  final ThemeWash? wash;
  final ThemeDecor? decor;
}

/// 一套主题的稳定 ID、分组和浅深两侧颜色。
class ThemePreset {
  const ThemePreset({
    required this.id,
    required this.family,
    required this.light,
    required this.dark,
  });

  final String id;
  final ThemeFamily family;
  final ThemeTone light, dark;

  /// 设置里存的键；空串表示 ECHO 默认的中性色板。
  static const key = 'themePreset';

  static ThemePreset? byId(String id) {
    for (final preset in themePresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  EchoColors colors(Brightness brightness) =>
      (brightness == Brightness.dark ? _darkCache : _lightCache)[id] ??=
          _resolve(brightness == Brightness.dark ? dark : light, brightness);

  static final _lightCache = <String, EchoColors>{};
  static final _darkCache = <String, EchoColors>{};

  static EchoColors _resolve(ThemeTone t, Brightness brightness) {
    final base = brightness == Brightness.dark
        ? EchoColors.dark
        : EchoColors.light;
    Color c(int v) => Color(0xFF000000 | v);
    final bg = c(t.background);
    final border = c(t.border);
    final muted = c(t.muted);
    return EchoColors(
      brightness: brightness,
      bg: bg,
      surface: c(t.surface),
      // 图标底、缩略图这类比卡片再深一级的面：PC 的悬停色有时和面板几乎一样，
      // 这里从卡片往辅助文字色推一档，保证在卡片上看得出来。
      surfaceHigh: Color.lerp(
        c(t.surface),
        brightness == Brightness.dark ? c(t.text) : muted,
        brightness == Brightness.dark ? .08 : .12,
      )!,
      fg: c(t.heading ?? t.text),
      fg2: muted,
      fg3: Color.lerp(muted, bg, .38)!,
      line: Color.lerp(bg, border, .6)!,
      hair: border,
      glass: brightness == Brightness.dark
          ? Color.lerp(bg, c(t.surface), .5)!.withValues(alpha: .62)
          : bg.withValues(alpha: .72),
      glassLine: border.withValues(alpha: .6),
      dockShadow: base.dockShadow,
      accent: c(t.accent),
      wash: t.wash,
      decor: t.decor,
      selection: c(t.selected),
    );
  }
}
