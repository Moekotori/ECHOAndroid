import 'package:material_ui/material_ui.dart';

import 'theme_decor.dart';

/// ECHO 的中性色板。界面本身不带色相；正在播放的标题和进度环用封面色（[tintInk]）。
@immutable
class EchoColors extends ThemeExtension<EchoColors> {
  const EchoColors({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.fg,
    required this.fg2,
    required this.fg3,
    required this.line,
    required this.hair,
    required this.glass,
    required this.glassLine,
    required this.dockShadow,
    this.accent,
    this.wash,
    this.decor,
    this.selection,
  });

  final Brightness brightness;
  final Color bg, surface, surfaceHigh;
  final Color fg, fg2, fg3;
  final Color line, hair;
  final Color glass, glassLine, dockShadow;
  final Color? accent;

  /// 主题的页面底纹；为空时页面是纯色 [bg]。由 `PageSurface` 画。
  final ThemeWash? wash;

  /// 带专属标记的主题（磁带、极夜、荧光屏、蓝图、水墨、yokko）的额外颜色。
  final ThemeDecor? decor;

  /// 主题给选中项（底栏当前标签）的底色；为空时用淡淡的正文色。
  final Color? selection;

  /// 收藏的心：专属主题有自己的颜色，其余跟正文色。
  Color get liked => decor?.like ?? fg;

  /// 删除等不可撤销操作的文字色，明暗主题通用。
  static const danger = Color(0xFFE5484D);

  static const dark = EchoColors(
    brightness: Brightness.dark,
    bg: Color(0xFF0F0F12),
    surface: Color(0xFF18181D),
    surfaceHigh: Color(0xFF232329),
    fg: Color(0xFFF5F5F7),
    fg2: Color(0xFFA1A1AA),
    fg3: Color(0xFF68686F),
    line: Color(0x12FFFFFF),
    hair: Color(0x1FFFFFFF),
    glass: Color(0x9E202026),
    glassLine: Color(0x1AFFFFFF),
    dockShadow: Color(0x80000000),
  );

  static const light = EchoColors(
    brightness: Brightness.light,
    bg: Color(0xFFF7F7F8),
    surface: Color(0xFFEFEFF2),
    surfaceHigh: Color(0xFFE5E5EA),
    fg: Color(0xFF111114),
    fg2: Color(0xFF5C5C66),
    fg3: Color(0xFF9A9AA3),
    line: Color(0x12111114),
    hair: Color(0x1F111114),
    glass: Color(0xB8FFFFFF),
    glassLine: Color(0x12111114),
    dockShadow: Color(0x2E1E1E32),
  );

  bool get springChime => decor?.shape == ThemeMark.springChime;
  bool get isDark => brightness == Brightness.dark;

  /// 封面强调色，用于文字与细线；深色提亮、浅色压暗以保证对比度。
  Color tintInk(double hue) =>
      accent ??
      (isDark
          ? HSLColor.fromAHSL(1, hue % 360, .85, .76).toColor()
          : HSLColor.fromAHSL(1, hue % 360, .62, .38).toColor());

  static EchoColors of(BuildContext context) =>
      Theme.of(context).extension<EchoColors>() ?? dark;

  @override
  EchoColors copyWith() => this;

  @override
  EchoColors lerp(EchoColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return EchoColors(
      brightness: t < .5 ? brightness : other.brightness,
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surfaceHigh: l(surfaceHigh, other.surfaceHigh),
      fg: l(fg, other.fg),
      fg2: l(fg2, other.fg2),
      fg3: l(fg3, other.fg3),
      line: l(line, other.line),
      hair: l(hair, other.hair),
      glass: l(glass, other.glass),
      glassLine: l(glassLine, other.glassLine),
      dockShadow: l(dockShadow, other.dockShadow),
      accent: accent == null || other.accent == null
          ? (t < .5 ? accent : other.accent)
          : Color.lerp(accent, other.accent, t),
      wash: ThemeWash.lerp(wash, other.wash, t, bg, other.bg),
      decor: ThemeDecor.lerp(decor, other.decor, t),
      selection: selection == null || other.selection == null
          ? (t < .5 ? selection : other.selection)
          : Color.lerp(selection, other.selection, t),
    );
  }
}
