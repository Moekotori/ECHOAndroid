import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';

/// 横滑时保持逐字和行间明暗，翻页停稳再对焦。只在进出翻页状态时通知。
class AuroraPageMotion extends InheritedWidget {
  const AuroraPageMotion({
    super.key,
    required this.turning,
    required super.child,
  });

  final bool turning;

  @override
  bool updateShouldNotify(AuroraPageMotion oldWidget) =>
      turning != oldWidget.turning;
}

/// 流光：大号粗体左对齐。当前行清晰明亮，越远的行越淡、越虚，像镜头景深；
/// 封面页的专辑封面下方也显示当前这句。
class AuroraLyrics extends LyricsStyle {
  const AuroraLyrics();

  /// 比「设置 → 歌词 → 字号」大一档，默认 22 时为 30。
  static double textSize(double fontSize) => fontSize + 8;

  @override
  String get name => '流光';

  @override
  String get description => '大字、近清远虚，封面上显示当前句';

  @override
  bool get lineOnCover => true;

  /// 单行句的高度：一行字加上 [lineVerticalInset]，与换行长句的行距一致，
  /// 当前行也正好停在锚点上。
  @override
  double rowExtent(double fontSize) =>
      (textSize(fontSize) * 1.2 + lineVerticalInset).ceilToDouble();

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        fontSize: textSize(fontSize),
        height: 1.2,
        fontWeight: FontWeight.w800,
        letterSpacing: -.4,
      );

  /// 换行的长句也留出与单行句相同的行距，免得几句挤成一段。
  @override
  double get lineVerticalInset => 24;

  @override
  double get anchor => .3;

  /// 右边多留一点，长句换行后右缘参差，不贴着屏幕边。
  @override
  EdgeInsets get padding => const EdgeInsets.fromLTRB(28, 0, 44, 0);

  @override
  Gradient? get edgeFade => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0x00000000),
      Color(0x66000000),
      Color(0xFF000000),
      Color(0xFF000000),
      Color(0x00000000),
    ],
    stops: [0, .07, .18, .78, 1],
  );

  @override
  TextStyle alternateTextStyle(double fontSize) => TextStyle(
    fontSize: (textSize(fontSize) * .42).roundToDouble(),
    height: 1.3,
    fontWeight: FontWeight.w600,
  );

  /// 译文与原文同一景深：一起虚化、缩小、变淡。
  @override
  Widget buildAlternates(
    BuildContext context,
    LyricLineState line,
    Widget alternates,
  ) => _focus(context, line, alternates);

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    // 只占文字本身的高度：带译文时原文与译文作为一组居中，行距留在组外。
    return Align(
      alignment: line.centered ? Alignment.center : Alignment.centerLeft,
      heightFactor: 1,
      child: _focus(
        context,
        line,
        DefaultTextStyle.merge(
          style: lineTextStyle(line.fontSize, current: line.current).copyWith(
            color: line.current ? s.ink : s.dim,
            // 逐字本身有尾音光晕，整行的阴影不必在每个字的画布上重复模糊。
            shadows: line.current && line.sweep == null
                ? [Shadow(color: s.ink.withValues(alpha: .28), blurRadius: 22)]
                : null,
          ),
          child: LyricText(line, restOpacity: s.ink == s.dim ? .38 : .62),
        ),
      ),
    );
  }

  /// 近清远虚：离当前行越远越虚、越淡，并略微缩小。
  /// 唱过的行比还没唱的更淡，一眼看出往哪读。
  Widget _focus(BuildContext context, LyricLineState line, Widget child) {
    final far = line.offset.abs();
    final duration = Motion.of(context, const Duration(milliseconds: 700));
    final turning =
        context
            .dependOnInheritedWidgetOfExactType<AuroraPageMotion>()
            ?.turning ??
        false;
    // 前后两行保留清晰字形，靠明暗区分当前句，远处再逐渐虚化。
    final blur =
        line.current || line.browsing || turning || Motion.reduced(context)
        ? 0.0
        : (far - 2).clamp(0, 4) * .75;
    final opacity = line.current
        ? 1.0
        : line.browsing
        ? .78
        : far <= 2
        ? (line.offset < 0 ? .55 : .74) - (far - 1) * .12
        : line.offset < 0
        ? (.5 - far * .06).clamp(.18, .38)
        : (.66 - far * .07).clamp(.24, .48);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: blur),
      duration: turning || line.browsing ? Duration.zero : duration,
      curve: Motion.emphasized,
      builder: (context, sigma, child) => ImageFiltered(
        enabled: sigma >= .05,
        imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: child,
      ),
      child: AnimatedScale(
        scale: line.current ? 1 : .95,
        alignment: line.centered ? Alignment.center : Alignment.centerLeft,
        duration: duration,
        curve: Motion.emphasized,
        child: AnimatedOpacity(
          opacity: opacity,
          duration: duration,
          curve: Motion.emphasized,
          child: child,
        ),
      ),
    );
  }
}
