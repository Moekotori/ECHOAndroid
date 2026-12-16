import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../catbot/catbot_signal.dart';
import 'phosphor_tone.dart';

/// 一条荧光频谱：每根柱子由一格格 LED 段叠成，低段荧光绿、高段发白，
/// 柱顶有停顿后落下的峰值帽。柱子快升慢落。
///
/// 频谱来自 [signal]（与 CatBot:3 同一来源）；这一刻没有频谱时柱子落到底，
/// 只剩一条虚线基线。随 [frame] 逐帧推进，暂停时停住。
class PhosphorSpectrum extends StatefulWidget {
  const PhosphorSpectrum({
    super.key,
    required this.signal,
    required this.frame,
    required this.position,
    this.height = 34,
  });

  final CatbotSignal signal;
  final ValueListenable<double> frame;
  final Duration Function() position;
  final double height;

  @override
  State<PhosphorSpectrum> createState() => _PhosphorSpectrumState();
}

class _PhosphorSpectrumState extends State<PhosphorSpectrum> {
  final _levels = _Levels();

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.height,
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _Bars(
          signal: widget.signal,
          frame: widget.frame,
          position: widget.position,
          levels: _levels,
        ),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// 柱高与峰值帽，跨帧保留。
class _Levels {
  Float32List raw = Float32List(0);
  Float32List bars = Float32List(0);
  Float32List peaks = Float32List(0);
  Float32List holds = Float32List(0);
  double last = double.nan;

  void resize(int n) {
    if (bars.length == n) return;
    raw = Float32List(n);
    bars = Float32List(n);
    peaks = Float32List(n);
    holds = Float32List(n);
  }

  void step(double t, bool has) {
    final dt = last.isNaN ? 0.0 : (t - last).clamp(0.0, .1);
    last = t;
    for (var i = 0; i < bars.length; i++) {
      final target = has ? raw[i] : 0.0;
      // 上升几乎即时，下落约 0.4 秒落完。
      bars[i] = target > bars[i]
          ? bars[i] + (target - bars[i]) * .7
          : math.max(target, bars[i] - dt * 2.4);
      if (bars[i] >= peaks[i]) {
        peaks[i] = bars[i];
        holds[i] = .45;
      } else if (holds[i] > 0) {
        holds[i] -= dt;
      } else {
        peaks[i] = math.max(bars[i], peaks[i] - dt * .9);
      }
    }
  }
}

class _Bars extends CustomPainter {
  _Bars({
    required this.signal,
    required this.frame,
    required this.position,
    required this.levels,
  }) : super(repaint: frame);

  final CatbotSignal signal;
  final ValueListenable<double> frame;
  final Duration Function() position;
  final _Levels levels;

  static const _barWidth = 5.0, _gap = 2.5, _segment = 2.0, _segGap = 1.4;

  @override
  void paint(Canvas canvas, Size size) {
    final n = ((size.width + _gap) / (_barWidth + _gap)).floor();
    if (n <= 1) return;
    levels.resize(n);
    final has = signal.spectrum(position(), levels.raw);
    levels.step(frame.value, has);

    final pitch = (size.width + _gap) / n;
    final w = pitch - _gap;
    final rows = (size.height / (_segment + _segGap)).floor();
    final low = Path(), high = Path(), caps = Path();
    for (var i = 0; i < n; i++) {
      final x = i * pitch;
      final lit = (levels.bars[i] * rows).round();
      for (var r = 0; r < lit; r++) {
        final y = size.height - (r + 1) * (_segment + _segGap) + _segGap;
        final cell = Rect.fromLTWH(x, y, w, _segment);
        (r >= rows * .72 ? high : low).addRect(cell);
      }
      final peak = (levels.peaks[i] * rows).round();
      if (peak > 0 && peak > lit) {
        final y = size.height - peak * (_segment + _segGap) + _segGap;
        caps.addRect(Rect.fromLTWH(x, y, w, _segment));
      }
    }
    // 基线：没有信号时也看得出这里是一台在等待的示波器。
    final base = Path();
    for (var x = 0.0; x < size.width; x += 6) {
      base.addRect(Rect.fromLTWH(x, size.height - 1, 3, 1));
    }
    canvas.drawPath(base, Paint()..color = PhosphorTone.line);

    final bloom = Paint()
      ..color = PhosphorTone.accent.withValues(alpha: .4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    canvas.drawPath(low, bloom);
    canvas.drawPath(high, bloom);
    canvas.drawPath(
      low,
      Paint()..color = PhosphorTone.accent.withValues(alpha: .85),
    );
    canvas.drawPath(high, Paint()..color = PhosphorTone.ink);
    canvas.drawPath(caps, Paint()..color = PhosphorTone.ink);
  }

  @override
  bool shouldRepaint(_Bars old) =>
      old.signal != signal || old.frame != frame || old.levels != levels;
}
