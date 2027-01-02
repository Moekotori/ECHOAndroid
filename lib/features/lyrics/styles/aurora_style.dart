import 'dart:ui' show ImageFilter, TileMode;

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

  /// 翻译、注音与原文合在同一景深层：由 [wrapRow] 统一虚化、缩放、变淡，避免每行做两次离屏模糊。
  @override
  Widget buildAlternates(
    BuildContext context,
    LyricLineState line,
    Widget alternates,
  ) => alternates;

  @override
  Widget wrapRow(BuildContext context, LyricLineState line, Widget row) =>
      _focus(context, line, row);

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final s = line.surface;
    final text = DefaultTextStyle.merge(
      style: lineTextStyle(line.fontSize, current: line.current).copyWith(
        color: line.current ? s.ink : s.dim,
        // 逐字本身有尾音光晕，整行的阴影不必在每个字的画布上重复模糊。
        shadows: line.current && line.sweep == null
            ? [Shadow(color: s.ink.withValues(alpha: .28), blurRadius: 22)]
            : null,
      ),
      child: LyricText(line, restOpacity: s.ink == s.dim ? .38 : .62),
    );
    // 只占文字本身的高度：带译文时原文与译文作为一组居中，行距留在组外。
    // 独立预览（singleLine）不经 LyricsView.wrapRow，保留自带景深层。
    return Align(
      alignment: line.centered ? Alignment.center : Alignment.centerLeft,
      heightFactor: 1,
      child: line.singleLine ? _focus(context, line, text) : text,
    );
  }

  // 按 0.375 px 量化模糊半径并复用 ImageFilter，配合行间相位错峰，
  // 避免 6 行景深模糊在同一帧同时触发离屏高斯模糊重算导致光栅超时。
  static const _blurStep = 0.375;
  static final _blurFilters = <int, ImageFilter>{};
  static ImageFilter _blurFilter(int step) => _blurFilters.putIfAbsent(
    step,
    () => ImageFilter.blur(
      sigmaX: step * _blurStep,
      sigmaY: step * _blurStep,
      tileMode: TileMode.decal,
    ),
  );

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
    return AnimatedScale(
      scale: line.current ? 1 : .95,
      alignment: line.centered ? Alignment.center : Alignment.centerLeft,
      duration: duration,
      curve: Motion.emphasized,
      child: AnimatedOpacity(
        opacity: opacity,
        duration: duration,
        curve: Motion.emphasized,
        child: _QuantizedBlur(
          targetSigma: blur,
          phaseSlot: line.index % 3,
          duration: turning || line.browsing ? Duration.zero : duration,
          curve: Motion.emphasized,
          child: child,
        ),
      ),
    );
  }
}

/// 景深模糊过渡：动画仍按 700ms 平滑推进，但仅在量化步进（0.25 px）变化时才触发
/// ImageFiltered 重建与 Vulkan 离屏模糊重算，避免 120Hz 每帧反复分配离屏纹理。
class _QuantizedBlur extends StatefulWidget {
  const _QuantizedBlur({
    required this.targetSigma,
    required this.phaseSlot,
    required this.duration,
    required this.curve,
    required this.child,
  });

  final double targetSigma;
  final int phaseSlot;
  final Duration duration;
  final Curve curve;
  final Widget child;

  @override
  State<_QuantizedBlur> createState() => _QuantizedBlurState();
}

class _QuantizedBlurState extends State<_QuantizedBlur>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..addListener(_onTick);
  late double _from = widget.targetSigma;
  late double _to = widget.targetSigma;
  late int _step = _quantize(widget.targetSigma, animating: false);

  int _quantize(double sigma, {required bool animating}) {
    if (sigma < AuroraLyrics._blurStep * .5) return 0;
    // 过渡期间按行号错开量化阈值（±0.125 px），让多行景深模糊分散在不同帧更新，
    // 动画结束后落回精确档位，肉眼无差异且单帧光栅峰值下降约 3 倍。
    final bias = animating ? (widget.phaseSlot - 1) * (AuroraLyrics._blurStep / 3) : 0.0;
    return ((sigma + bias) / AuroraLyrics._blurStep).round().clamp(0, 16);
  }

  double get _currentSigma {
    if (!_controller.isAnimating) return _to;
    final t = widget.curve.transform(_controller.value);
    return _from + (_to - _from) * t;
  }

  void _onTick() {
    final next = _quantize(
      _currentSigma,
      animating: _controller.isAnimating && _controller.value < 1,
    );
    if (next != _step) setState(() => _step = next);
  }

  @override
  void didUpdateWidget(_QuantizedBlur old) {
    super.didUpdateWidget(old);
    if (old.targetSigma == widget.targetSigma) return;
    _from = _currentSigma;
    _to = widget.targetSigma;
    if (widget.duration == Duration.zero) {
      _controller.stop();
      _step = _quantize(_to, animating: false);
      return;
    }
    _controller
      ..duration = widget.duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _step > 0;
    return RepaintBoundary(
      child: ImageFiltered(
        enabled: enabled,
        imageFilter: AuroraLyrics._blurFilter(enabled ? _step : 1),
        child: widget.child,
      ),
    );
  }
}
