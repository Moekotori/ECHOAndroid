import 'package:material_ui/material_ui.dart';

/// 「消息」样式的配色。底色近黑（浅色时近白），带一丝封面色相；
/// 当前这句的气泡染封面色，其余气泡是同色相的浅灰。
@immutable
class ChatTone {
  const ChatTone._({
    required this.brightness,
    required this.bg,
    required this.bgTop,
    required this.bubble,
    required this.lit,
    required this.litEnd,
    required this.ink,
    required this.litInk,
    required this.accent,
    required this.field,
    required this.fieldActive,
    required this.muted,
    required this.stamp,
    required this.hairline,
    required this.shadow,
  });

  factory ChatTone.of(Brightness brightness, double hue) =>
      brightness == Brightness.dark
      ? ChatTone._(
          brightness: brightness,
          bg: _hsl(hue, .16, .05),
          bgTop: _hsl(hue, .22, .085),
          bubble: _hsl(hue, .11, .135),
          lit: _hsl(hue - 6, .48, .44),
          litEnd: _hsl(hue + 14, .52, .34),
          ink: const Color(0xFFEDEDF0),
          litInk: const Color(0xFFFFFFFF),
          accent: _hsl(hue + 4, .72, .7),
          field: _hsl(hue, .11, .11),
          fieldActive: _hsl(hue, .13, .145),
          muted: const Color(0x52FFFFFF),
          stamp: const Color(0x0DFFFFFF),
          hairline: const Color(0x0FFFFFFF),
          shadow: const Color(0x66000000),
        )
      : ChatTone._(
          brightness: brightness,
          bg: _hsl(hue, .2, .952),
          bgTop: _hsl(hue, .3, .975),
          bubble: _hsl(hue, .4, .995),
          lit: _hsl(hue - 6, .62, .6),
          litEnd: _hsl(hue + 14, .6, .5),
          ink: const Color(0xFF1B1A20),
          litInk: const Color(0xFFFFFFFF),
          accent: _hsl(hue + 4, .6, .5),
          field: _hsl(hue, .4, .995),
          fieldActive: _hsl(hue, .3, .975),
          muted: const Color(0x6B000000),
          stamp: _hsl(hue, .22, .905),
          hairline: const Color(0x0D000000),
          shadow: _hsl(hue, .3, .25).withValues(alpha: .1),
        );

  final Brightness brightness;

  /// 页面底色（下半），往上渐变到 [bgTop]。
  final Color bg, bgTop;

  /// 已唱过的消息气泡。
  final Color bubble;

  /// 正在唱的这句的气泡：从 [lit] 斜向渐变到 [litEnd]。
  final Color lit, litEnd;

  /// 一般文字；已唱过的消息再降一点透明度。
  final Color ink;

  /// 正在唱的这句的文字。
  final Color litInk;

  /// 强调色：「正在输入」、进度、播放键、收藏。
  final Color accent;

  /// 底部「输入框」，拖动进度时换成 [fieldActive]。
  final Color field, fieldActive;

  /// 时间、系统提示等小字。
  final Color muted;

  /// 时间戳、系统提示的小胶囊底色。
  final Color stamp;

  /// 气泡、输入框的细描边与顶栏分隔线。
  final Color hairline;

  /// 气泡与输入框的柔和投影。
  final Color shadow;

  Color get pastInk => ink.withValues(alpha: .86);

  /// 页面背景：上方带一点封面色，往下沉到 [bg]。
  Gradient get backdrop => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [bgTop, bg],
  );
}

Color _hsl(double h, double s, double l) =>
    HSLColor.fromAHSL(1, h % 360, s, l).toColor();
