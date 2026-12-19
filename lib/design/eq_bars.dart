import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'visual_ticks.dart';

/// 正在播放标记的三根跳动竖条。暂停时停在当前高度。
class EqBars extends StatefulWidget {
  const EqBars({
    super.key,
    required this.playing,
    this.color = const Color(0xFFFFFFFF),
    this.size = const Size(15, 18),
  });

  final bool playing;
  final Color color;
  final Size size;

  @override
  State<EqBars> createState() => _EqBarsState();
}

class _EqBarsState extends State<EqBars> with VisualTicks {
  final _phase = ValueNotifier(.3);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(EqBars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    visualRate = widget.playing && !Motion.reduced(context)
        ? VisualRate.animation(context)
        : null;
  }

  @override
  void onVisualTick(Duration delta) {
    _phase.value = (_phase.value + delta.inMicroseconds / 1e6) % 1;
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: widget.size,
      painter: _BarsPainter(_phase, widget.color),
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.t, this.color) : super(repaint: t);
  final ValueNotifier<double> t;
  final Color color;
  static const _phase = [0.0, .4, .7];

  @override
  void paint(Canvas canvas, Size size) {
    const n = 3;
    final bw = size.width / (n + (n - 1) * .67);
    final gap = bw * .67;
    final paint = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      final v = .5 + .5 * math.sin(2 * math.pi * (t.value + _phase[i]));
      final h = size.height * (.28 + .72 * v);
      final x = i * (bw + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, size.height - h, bw, h),
          Radius.circular(bw / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.color != color || old.t != t;
}
