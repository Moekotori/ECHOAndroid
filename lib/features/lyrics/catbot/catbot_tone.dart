import 'package:material_ui/material_ui.dart';

/// CatBot:3 舞台的四色：纸底、墨蓝主色、明黄强调和近黑细线。
///
/// 取自 PC 端 `lyrics_view/catbot/settings.rs` 的默认值；深色按 PC 的做法把每个通道取反，
/// 接近纯白、纯黑的通道收到 #eeeeee、#111111。
@immutable
class CatbotTone {
  const CatbotTone({
    required this.bg,
    required this.primary,
    required this.accent,
    required this.ink,
  });

  static const paper = CatbotTone(
    bg: Color(0xFFE8E4DC),
    primary: Color(0xFF0F1C4A),
    accent: Color(0xFFE6B817),
    ink: Color(0xFF0A0A0A),
  );

  static final night = CatbotTone(
    bg: _invert(paper.bg),
    primary: _invert(paper.primary),
    accent: _invert(paper.accent),
    ink: _invert(paper.ink),
  );

  static CatbotTone of(Brightness b) => b == Brightness.dark ? night : paper;

  final Color bg, primary, accent, ink;

  bool get dark => bg.computeLuminance() < .2;

  Color p(double a) => primary.withValues(alpha: a);
  Color a(double a) => accent.withValues(alpha: a);
  Color i(double a) => ink.withValues(alpha: a);

  /// 强调色上的文字：浅色是黄底墨蓝字，深色是蓝底米白字，都用主色。
  Color get onAccent => primary;
}

Color _invert(Color c) {
  final v = c.toARGB32() ^ 0x00FFFFFF;
  int ch(int shift) => (v >> shift) & 255;
  if ([16, 8, 0].every((s) => ch(s) > 238)) return const Color(0xFFEEEEEE);
  if ([16, 8, 0].every((s) => ch(s) < 17)) return const Color(0xFF111111);
  return Color(v | 0xFF000000);
}

/// 舞台文字用 Outfit，中日文字落到应用自带的界面字体，数字等宽便于读数不跳。
const catbotFont = 'EchoOutfit';

TextStyle catbotText(
  double size,
  Color color, {
  FontWeight? weight,
  double height = 1.2,
  double spacing = 0,
}) => TextStyle(
  fontFamily: catbotFont,
  fontFamilyFallback: const ['EchoUiSC'],
  fontSize: size,
  height: height,
  color: color,
  fontWeight: weight,
  letterSpacing: spacing,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// `01:23.45`，读数用。
String catbotClock(Duration d) {
  final cs = (d.inMilliseconds.clamp(0, 1 << 31) / 10).floor();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(cs ~/ 6000)}:${two(cs ~/ 100 % 60)}.${two(cs % 100)}';
}

/// `01:23`。
String catbotShortClock(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 31);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(s ~/ 60)}:${two(s % 60)}';
}
