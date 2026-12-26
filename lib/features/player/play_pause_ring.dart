import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/visual_ticks.dart';
import '../../l10n/localization.dart';
import 'player_glyphs.dart';

/// 播放/暂停键，外圈即进度。图标在两态间变形，进度从时间锚点采样，
/// 换歌时圆环平滑收回而不是跳到零。
class PlayPauseRing extends StatefulWidget {
  const PlayPauseRing({
    super.key,
    required this.playing,
    required this.progress,
    required this.color,
    required this.onToggle,
  });

  final bool playing;
  final double Function() progress;
  final Color color;
  final VoidCallback onToggle;

  @override
  State<PlayPauseRing> createState() => _PlayPauseRingState();
}

class _PlayPauseRingState extends State<PlayPauseRing> with VisualTicks {
  late final _shown = ValueNotifier<double>(widget.progress());
  bool _reduced = false;
  VisualRate _motion = VisualRate.motion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _motion = VisualRate.animation(context);
    _sync();
  }

  @override
  void didUpdateWidget(PlayPauseRing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (!TickerMode.valuesOf(context).enabled) return;
    final target = widget.progress();
    if (!_reduced && (target - _shown.value).abs() > .01) {
      visualRate = _motion;
    } else {
      _shown.value = target;
      visualRate = widget.playing ? VisualRate.progress : null;
    }
  }

  @override
  void onVisualTick(Duration delta) {
    final target = widget.progress();
    final current = _shown.value;
    if (_reduced || (target - current).abs() < .01) {
      _shown.value = target;
      visualRate = widget.playing ? VisualRate.progress : null;
    } else {
      _shown.value =
          current +
          (target - current) * (1 - math.exp(-delta.inMicroseconds / 90000));
      visualRate = _motion;
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .86,
      semanticLabel: widget.playing ? context.l10n.pause : context.l10n.play,
      onTap: () {
        EchoHaptics.lightImpact(context);
        widget.onToggle();
      },
      // 进度环单独成层，不连带重录整条播放条和底栏。
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: 44,
          child: CustomPaint(
            painter: _RingPainter(
              _shown,
              c.hair,
              widget.color,
              c.decor?.progress,
            ),
            child: Center(
              child: PlayPauseGlyph(
                playing: widget.playing,
                color: c.fg,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.track, this.color, this.blend)
    : super(repaint: value);
  final ValueListenable<double> value;
  final Color track, color;

  /// 主题的进度双色：已播部分从起点的第一色渐到播放头的第二色。
  final (Color, Color)? blend;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(2.2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    final sweep = value.value.clamp(0.0, 1.0) * math.pi * 2;
    if (sweep <= .001) return;
    final b = blend;
    if (b != null) {
      paint.shader = SweepGradient(
        endAngle: sweep,
        colors: [b.$1, b.$2],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    } else {
      paint.color = color;
    }
    canvas.drawArc(rect, -math.pi / 2, sweep, false, paint);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color ||
      old.track != track ||
      old.blend != blend ||
      old.value != value;
}
