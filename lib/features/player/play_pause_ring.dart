import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import 'player_glyphs.dart';

/// 播放/暂停键，外圈即进度。图标在两态间变形；进度每帧从时间锚点读取，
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

class _PlayPauseRingState extends State<PlayPauseRing>
    with TickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  late final _shown = ValueNotifier<double>(widget.progress());
  Duration? _last;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void didUpdateWidget(PlayPauseRing old) {
    super.didUpdateWidget(old);
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = _last == null ? .016 : (elapsed - _last!).inMicroseconds / 1e6;
    _last = elapsed;
    final target = widget.progress();
    final current = _shown.value;
    final next = current + (target - current) * (1 - math.exp(-dt / .09));
    _shown.value = next;
    if (!widget.playing && (target - next).abs() < .0005) {
      _shown.value = target;
      _last = null;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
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
        HapticFeedback.lightImpact();
        widget.onToggle();
      },
      // 进度环播放时逐帧重画，单独成层，不连带重录整条播放条和底栏。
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
