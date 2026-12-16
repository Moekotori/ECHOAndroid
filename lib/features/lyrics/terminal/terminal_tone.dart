import 'package:material_ui/material_ui.dart';

/// Terminal Code 的配色，取自 PC 端同名样式，随应用深浅色切换。
@immutable
class TerminalTone {
  const TerminalTone._({
    required this.bg,
    required this.text,
    required this.muted,
    required this.future,
    required this.accent,
    required this.ok,
    required this.error,
    required this.border,
    required this.faint,
    required this.hover,
    required this.glow,
  });

  static const dark = TerminalTone._(
    bg: Color(0xFF1F1E1D),
    text: Color(0xFFEDEBE6),
    muted: Color(0xFF9C9A94),
    future: Color(0xFF8F8D87),
    accent: Color(0xFFD77757),
    ok: Color(0xFF4EBA65),
    error: Color(0xFFFF6B80),
    border: Color(0xFF4A4844),
    faint: Color(0xFF33322F),
    hover: Color(0xFF2A2927),
    glow: Color(0xFFF5C2AB),
  );

  static const light = TerminalTone._(
    bg: Color(0xFFFAF9F5),
    text: Color(0xFF2B2926),
    muted: Color(0xFF73716B),
    future: Color(0xFF7F7D76),
    accent: Color(0xFFC15F3C),
    ok: Color(0xFF2C7A39),
    error: Color(0xFFC8364B),
    border: Color(0xFFCFCCC2),
    faint: Color(0xFFE6E3DA),
    hover: Color(0xFFF0EEE7),
    glow: Color(0xFFEBA287),
  );

  static TerminalTone of(Brightness b) => b == Brightness.dark ? dark : light;

  final Color bg, text, muted, future, accent, ok, error, border, faint, hover;

  /// 状态行扫光的亮端。
  final Color glow;
}

/// 等宽正文；中日文字落到应用自带的界面字体。
const terminalFont = 'EchoMono';
const terminalFallback = ['monospace', 'Menlo', 'EchoUiSC'];

TextStyle terminalText(double size, Color color, {FontWeight? weight}) =>
    TextStyle(
      fontFamily: terminalFont,
      fontFamilyFallback: terminalFallback,
      fontSize: size,
      height: 1.45,
      color: color,
      fontWeight: weight,
      letterSpacing: 0,
    );
