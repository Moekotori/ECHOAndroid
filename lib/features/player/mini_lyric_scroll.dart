import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:material_ui/material_ui.dart';

import '../lyrics/lyrics_clock.dart';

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
  });
  final String text;
  final TextStyle style;
  final LyricsClock clock;
  final int index;
  final bool playing;
  final double speed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final direction = Directionality.of(context);
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: direction,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final distance = painter.width - box.maxWidth;
      painter.dispose();
      final start = clock.lines[index].at;
      final end = clock.endOf(index) ?? start + const Duration(seconds: 6);
      final span = (end - start).inMilliseconds;
      if (distance <= 0 || span < 800) {
        return Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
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
            child: Text(text, maxLines: 1, softWrap: false, style: style),
          ),
        ),
      );
    },
  );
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
