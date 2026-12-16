import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/motion.dart';

/// 迷你播放条左侧的唱片。播放时像唱盘一样逐渐起转，暂停时缓缓停下，而不是瞬间停住。
class SpinningDisc extends StatefulWidget {
  const SpinningDisc({
    super.key,
    required this.cover,
    required this.playing,
    this.size = 46,
  });

  final CoverArt cover;
  final bool playing;
  final double size;

  @override
  State<SpinningDisc> createState() => _SpinningDiscState();
}

class _SpinningDiscState extends State<SpinningDisc>
    with SingleTickerProviderStateMixin {
  static const _cruise = 2 * math.pi / 10; // 10 秒一圈
  late final Ticker _ticker = createTicker(_tick);
  final _angle = ValueNotifier<double>(0);
  double _velocity = 0;
  Duration? _last;

  @override
  void initState() {
    super.initState();
    if (widget.playing) {
      _velocity = _cruise;
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(SpinningDisc old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_ticker.isActive) _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = _last == null ? 0.0 : (elapsed - _last!).inMicroseconds / 1e6;
    _last = elapsed;
    if (Motion.reduced(context)) {
      _stop();
      return;
    }
    final target = widget.playing ? _cruise : 0.0;
    final tau = widget.playing ? .5 : .8;
    _velocity += (target - _velocity) * (1 - math.exp(-dt / tau));
    _angle.value = (_angle.value + _velocity * dt) % (2 * math.pi);
    if (!widget.playing && _velocity < .004) _stop();
  }

  void _stop() {
    _velocity = 0;
    _last = null;
    _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _angle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    // 转动逐帧改变换矩阵，整张唱片单独成层，不连带重录外面的播放条和底栏。
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: s,
        child: Stack(
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _angle,
              builder: (context, a, child) =>
                  Transform.rotate(angle: a, child: child),
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const CustomPaint(painter: _GroovePainter()),
                    Center(
                      child: SizedBox.square(
                        dimension: s * .61,
                        child: AnimatedSwitcher(
                          duration: Motion.of(context, Motion.slow),
                          switchInCurve: Motion.emphasized,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(
                              scale: Tween(begin: .6, end: 1.0).animate(anim),
                              child: child,
                            ),
                          ),
                          child: CoverImage(
                            widget.cover,
                            key: ValueKey(widget.cover),
                            radius: s,
                            border: false,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 不随唱片转动的高光，像灯光打在胶木上。
            const Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _SheenPainter()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroovePainter extends CustomPainter {
  const _GroovePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF1E1E23));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = const Color(0xFF0A0A0C);
    for (var d = r - 1.3; d > r * .32; d -= 2.6) {
      canvas.drawCircle(c, d, groove);
    }
    canvas.drawCircle(
      c,
      r - .5,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0x14FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_GroovePainter old) => false;
}

class _SheenPainter extends CustomPainter {
  const _SheenPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawOval(
      rect,
      Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0x00FFFFFF),
            Color(0x1FFFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x14FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0, .12, .25, .5, .62, .75],
          transform: GradientRotation(-.6),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => false;
}
