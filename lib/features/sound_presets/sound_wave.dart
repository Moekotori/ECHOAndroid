import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/motion.dart';

const _tau = 2 * math.pi;

double _s(double v) => math.sin(_tau * v);

double _tanh(double v) {
  final e = math.exp(2 * v);
  return (e - 1) / (e + 1);
}

double _frac(double v) => v - v.floorToDouble();

/// 稳定的伪随机，用于黑胶噼啪声的位置。
double _hash(int n) => _frac(math.sin(n * 12.9898) * 43758.5453);

/// 每个预设的示意波形：x 取 0…1，t 为秒，返回值约在 −1…1。
/// 第二个值是另一声道，只在与声场有关的预设里出现。
///
/// 图形只表达听感差异，不是真实的处理结果。
(double, double?) soundPresetWave(PlaybackSoundPreset p, double x, double t) {
  switch (p) {
    case PlaybackSoundPreset.vocal:
      final d = (x - .5) / .2;
      return ((.3 + .7 * math.exp(-d * d)) * _s(3.5 * x - .6 * t), null);
    case PlaybackSoundPreset.bass:
      return (.95 * _s(1.4 * x - .3 * t) + .1 * _s(4 * x - .8 * t), null);
    case PlaybackSoundPreset.warm:
      return (.68 * _s(2.4 * x - .4 * t) + .14 * _s(4.8 * x - .8 * t), null);
    case PlaybackSoundPreset.night:
      return (.42 * _tanh(2.6 * _s(2.5 * x - .45 * t)), null);
    case PlaybackSoundPreset.deEss:
      final hi = .12 * (1 - .8 * _s(2 * x - .5 * t).abs());
      return (.7 * _s(2 * x - .5 * t) + hi * _s(16 * x - 2 * t), null);
    case PlaybackSoundPreset.transient:
      final ph = _frac(3 * x - .5 * t);
      return (math.exp(-ph * 7) * _s(ph * 3.5), null);
    case PlaybackSoundPreset.wide:
      final drift = .08 * _s(.25 * t);
      return (
        .7 * _s(2.4 * x - .5 * t + drift),
        .7 * _s(2.4 * x - .5 * t + .22 - drift),
      );
    case PlaybackSoundPreset.headphones:
      final y = .66 * _s(2.6 * x - .5 * t);
      return (y, .66 * _s(2.6 * x - .5 * t + .1));
    case PlaybackSoundPreset.live:
      final ph = _frac(2 * x - .35 * t);
      return (math.exp(-ph * 5.5) * _s(ph * 9), null);
    case PlaybackSoundPreset.hall:
      final ph = _frac(2 * x - .3 * t);
      return (.92 * math.exp(-ph * 2) * _s(ph * 9), null);
    case PlaybackSoundPreset.echo:
      final ph = _frac(1.6 * x - .3 * t) * 3;
      final k = ph.floor();
      final f = ph - k;
      return (
        math.pow(.5, k).toDouble() * math.exp(-f * 5) * _s(f * 2.5),
        null,
      );
    case PlaybackSoundPreset.tape:
      final wow = .06 * _s(.6 * t + x);
      return (.85 * _tanh(1.3 * _s(2.5 * x - .45 * t + wow)), null);
    case PlaybackSoundPreset.tube:
      final y = _tanh(2.2 * _s(2.2 * x - .45 * t));
      return (.8 * y + .1 * _s(4.4 * x - .9 * t), null);
    case PlaybackSoundPreset.vinyl:
      final n = (x * 72).floor() + (t * 6).floor() * 131;
      final crack = _hash(n) > .94 ? (_hash(n + 7) - .5) * .9 : 0.0;
      return (.58 * _s(2.2 * x - .4 * t) + crack, null);
    case PlaybackSoundPreset.telephone:
      return ((.95 * _s(5 * x - .7 * t)).clamp(-.38, .38), null);
    case PlaybackSoundPreset.digital:
      final v = .85 * _s(2 * x - .45 * t);
      return ((v * 2.5).roundToDouble() / 2.5, null);
    case PlaybackSoundPreset.autoPan:
      final e = .5 + .5 * _s(.22 * t);
      final y = .85 * _s(3 * x - .6 * t);
      return (e * y, (1 - e) * y);
    case PlaybackSoundPreset.tremolo:
      final env = .3 + .7 * (.5 + .5 * _s(2.5 * x - .8 * t));
      return (.9 * env * _s(8 * x - 1.2 * t), null);
    case PlaybackSoundPreset.phaser:
      return (.78 * _s(3 * x - .5 * t + .3 * _s(1.2 * x - .25 * t)), null);
    case PlaybackSoundPreset.flanger:
      final sweep = 1 + .18 * _s(.18 * t);
      return (
        .46 * _s(3 * x - .5 * t) + .42 * _s(3 * sweep * x - .5 * t),
        null,
      );
    case PlaybackSoundPreset.autoWah:
      final w = .5 + .5 * _s(.3 * t);
      return (.8 * _s(x * (1.8 + 3.2 * w) - .6 * t), null);
    case PlaybackSoundPreset.ringMod:
      return (.95 * _s(1.1 * x - .2 * t) * _s(7 * x - 1.1 * t), null);
  }
}

/// 预设的示意波形线。切换预设时两条曲线插值过渡；[amplitude] 变化也有动画。
///
/// 只有 [animate] 为真时才持有时钟；离屏页面随 TickerMode 一起停下。
class SoundWave extends StatefulWidget {
  const SoundWave({
    super.key,
    required this.preset,
    required this.color,
    this.amplitude = 1,
    this.animate = false,
    this.strokeWidth = 2,
    this.samples = 72,
  });

  final PlaybackSoundPreset preset;
  final Color color;
  final double amplitude;
  final bool animate;
  final double strokeWidth;
  final int samples;

  @override
  State<SoundWave> createState() => _SoundWaveState();
}

class _SoundWaveState extends State<SoundWave> with TickerProviderStateMixin {
  // 静止帧取在第 2 秒：此时左右流动等预设已能看出特征。
  final _time = ValueNotifier(2.0);
  late final Ticker _ticker = createTicker(
    (elapsed) => _time.value = _base + elapsed.inMicroseconds / 1e6,
  );
  double _base = 2;
  late final _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  );
  late final _amp = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.amplitude,
    upperBound: 2,
  );
  late PlaybackSoundPreset _from = widget.preset;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _syncTicker();
  }

  @override
  void didUpdateWidget(SoundWave old) {
    super.didUpdateWidget(old);
    if (old.preset != widget.preset) {
      _from = old.preset;
      if (_reduced) {
        _morph.value = 1;
      } else {
        _morph.forward(from: 0);
      }
    }
    if (old.amplitude != widget.amplitude) {
      if (_reduced) {
        _amp.value = widget.amplitude;
      } else {
        _amp.animateTo(widget.amplitude, curve: Motion.emphasized);
      }
    }
    _syncTicker();
  }

  void _syncTicker() {
    final run = widget.animate && !_reduced;
    if (run && !_ticker.isActive) {
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _base = _time.value;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _morph.dispose();
    _amp.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.infinite,
      painter: _WavePainter(
        time: _time,
        morph: _morph,
        amp: _amp,
        from: _from,
        to: widget.preset,
        color: widget.color,
        strokeWidth: widget.strokeWidth,
        samples: widget.samples,
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.time,
    required this.morph,
    required this.amp,
    required this.from,
    required this.to,
    required this.color,
    required this.strokeWidth,
    required this.samples,
  }) : super(repaint: Listenable.merge([time, morph, amp]));

  final ValueNotifier<double> time;
  final Animation<double> morph, amp;
  final PlaybackSoundPreset from, to;
  final Color color;
  final double strokeWidth;
  final int samples;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final m = Motion.emphasized.transform(morph.value.clamp(0.0, 1.0));
    final a = amp.value;
    final mid = size.height / 2;
    final half = (size.height - strokeWidth) / 2;
    final left = Path();
    final right = Path();
    var stereo = false;
    for (var i = 0; i <= samples; i++) {
      final x = i / samples;
      // 两端收拢到中线，让线条像一段被截取的信号。
      final taper = math.pow(math.sin(math.pi * x), .55).toDouble();
      final (l1, r1) = soundPresetWave(to, x, t);
      var l = l1;
      var r = r1;
      if (m < 1) {
        final (l0, r0) = soundPresetWave(from, x, t);
        l = l0 + (l1 - l0) * m;
        r = r0 == null && r1 == null
            ? null
            : (r0 ?? l0) + ((r1 ?? l1) - (r0 ?? l0)) * m;
      }
      final px = x * size.width;
      final ly = mid - l * half * a * taper;
      if (i == 0) {
        left.moveTo(px, ly);
      } else {
        left.lineTo(px, ly);
      }
      if (r != null) {
        stereo = true;
        final ry = mid - r * half * a * taper;
        if (i == 0) {
          right.moveTo(px, ry);
        } else {
          right.lineTo(px, ry);
        }
      }
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    if (stereo) {
      canvas.drawPath(right, paint..color = color.withValues(alpha: .38));
    }
    canvas.drawPath(left, paint..color = color);
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.from != from ||
      old.to != to ||
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.samples != samples;
}
