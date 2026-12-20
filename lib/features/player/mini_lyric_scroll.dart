import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/visual_ticks.dart';
import '../lyrics/lyric_text.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_font.dart';
import '../lyrics/lyrics_style.dart';
import '../lyrics/lyrics_surface.dart';
import '../lyrics/word_effect.dart';

/// 短句直接显示。只有超出可用宽度的长句才创建动画。
class MiniLyricScroll extends StatelessWidget {
  const MiniLyricScroll({
    super.key,
    required this.text,
    required this.style,
    required this.clock,
    required this.index,
    required this.playing,
    required this.speed,
    this.scroll = true,
    this.effect,
    this.hue = 0,
  });
  final String text;
  final TextStyle style;
  final LyricsClock clock;
  final int index;
  final bool playing;
  final double speed;
  final bool scroll;
  final WordEffect? effect;
  final double hue;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final direction = Directionality.of(context);
      final font = lyricsFontStyle(
        context,
        DefaultTextStyle.of(context).style.merge(style),
      );
      final painter = TextPainter(
        text: TextSpan(text: text, style: font),
        textDirection: direction,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final distance = painter.width - box.maxWidth;
      painter.dispose();
      final start = clock.lines[index].at;
      final end = clock.endOf(index) ?? start + const Duration(seconds: 6);
      final span = (end - start).inMilliseconds;
      final content = effect != null
          ? _MiniHighlight(
              clock: clock,
              index: index,
              text: text,
              font: font,
              effect: effect!,
              hue: hue,
              playing: playing,
            )
          : Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: font,
            );
      if (!scroll || distance <= 0 || span < 800) return content;
      return ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: 0,
          maxWidth: double.infinity,
          fit: OverflowBoxFit.deferToChild,
          child: _LineTravel(
            distance: direction == TextDirection.rtl ? distance : -distance,
            elapsed: (clock.now - start).inMilliseconds.clamp(0, span),
            span: span,
            speed: playing ? speed : 0,
            child: content,
          ),
        ),
      );
    },
  );
}

/// Keep the animation local to the glyph painter. The bar rebuilds on line changes only.
class _MiniHighlight extends StatefulWidget {
  const _MiniHighlight({
    required this.clock,
    required this.index,
    required this.text,
    required this.font,
    required this.effect,
    required this.hue,
    required this.playing,
  });
  final LyricsClock clock;
  final int index;
  final String text;
  final TextStyle font;
  final WordEffect effect;
  final double hue;
  final bool playing;

  @override
  State<_MiniHighlight> createState() => _MiniHighlightState();
}

class _MiniHighlightState extends State<_MiniHighlight> with VisualTicks {
  final _sung = ValueNotifier<double>(0);

  @override
  void onVisualTick(Duration delta) => _measure();

  void _measure() {
    final clock = widget.clock;
    final line = clock.lines[widget.index];
    final end = clock.endOf(widget.index);
    final now = clock.now;
    if (line.hasWords) {
      final leading = line.text.length - line.text.trimLeft().length;
      _sung.value = (line.sungChars(now, lineEnd: end) - leading).clamp(
        0.0,
        widget.text.length.toDouble(),
      );
    } else if (end != null && end > line.at) {
      _sung.value =
          widget.text.length *
          ((now - line.at).inMicroseconds / (end - line.at).inMicroseconds)
              .clamp(0.0, 1.0);
    }
  }

  void _sync() {
    _measure();
    // 迷你栏的短句和唱片共用刷新时钟。定位时仍立即按播放位置校正。
    visualRate =
        widget.playing &&
            widget.clock.running.value &&
            widget.clock.value == widget.index
        ? VisualRate.motion
        : null;
  }

  @override
  void initState() {
    super.initState();
    widget.clock.running.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(_MiniHighlight old) {
    super.didUpdateWidget(old);
    if (old.clock != widget.clock) {
      old.clock.running.removeListener(_sync);
      widget.clock.running.addListener(_sync);
    }
    _sync();
  }

  @override
  void dispose() {
    widget.clock.running.removeListener(_sync);
    _sung.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    return DefaultTextStyle.merge(
      style: widget.font.copyWith(color: colors.fg),
      child: LyricText(
        LyricLineState(
          text: widget.text,
          index: widget.index,
          offset: 0,
          fontSize: widget.font.fontSize ?? 12,
          surface: LyricsSurface.fromColors(colors, widget.hue),
          effect: widget.effect,
          singleLine: true,
          sweep: _sung,
        ),
        restOpacity: .48,
      ),
    );
  }
}

class _LineTravel extends StatefulWidget {
  const _LineTravel({
    required this.distance,
    required this.elapsed,
    required this.span,
    required this.speed,
    required this.child,
  });
  final double distance, speed;
  final int elapsed, span;
  final Widget child;

  @override
  State<_LineTravel> createState() => _LineTravelState();
}

class _LineTravelState extends State<_LineTravel>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_LineTravel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    _progress.value = widget.elapsed / widget.span;
    final remaining = widget.span - widget.elapsed;
    if (widget.speed > 0 && remaining > 0) {
      _progress.animateTo(
        1,
        duration: Duration(milliseconds: (remaining / widget.speed).round()),
      );
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    child: widget.child,
    builder: (context, child) => Transform.translate(
      offset: Offset(
        widget.distance * ((_progress.value - .12) / .76).clamp(0.0, 1.0),
        0,
      ),
      child: child,
    ),
  );
}
