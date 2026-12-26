import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'hyperlane_backdrop.dart' show glow, star;
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';

/// 与 GPUI hyperlane/spectrum.rs 和 hyperflip/spectrum.rs 共用的视觉比例。
class HyperlaneSpectrum extends CustomPainter {
  HyperlaneSpectrum(
    this.look,
    this.ink,
    this.frame, {
    this.coverEdge = 0,
    this.spine = false,
  }) : super(repaint: frame);

  final HyperlaneLook look;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final double coverEdge;
  final bool spine;
  static const _bands = HyperlaneFrame.bands;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (frame.energy <= .001 && look != HyperlaneLook.mirrorPulse) {
      _rest(canvas, size);
      return;
    }
    switch (look) {
      case HyperlaneLook.hyperlaneSp:
        if (spine) {
          _bars(canvas, size, 17);
        } else {
          _waves(canvas, size);
        }
      case HyperlaneLook.mirrorPulse:
        _wings(canvas, size);
      case HyperlaneLook.prismFlip:
      case HyperlaneLook.starflow:
        _levels(canvas, size);
    }
  }

  Paint _ramp(Size s, Color left, Color right) => Paint()
    ..shader = ui.Gradient.linear(Offset.zero, Offset(s.width, 0), [
      left,
      right,
    ]);

  // 直通或无采样时只画装饰线，避免留下空网格或看起来正在跳动的假频谱。
  void _rest(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final start = ink.surface.accent;
    if (spine) {
      final x = w / 2;
      c.drawLine(
        Offset(x, 0),
        Offset(x, h),
        Paint()
          ..shader = ui.Gradient.linear(Offset(x, 0), Offset(x, h), [
            start.withValues(alpha: .06),
            start.withValues(alpha: .76),
          ]),
      );
      final mark = Paint()..color = start;
      for (var i = 0; i < 3; i++) {
        c.drawCircle(Offset(x, h - 2 - i * 7), 1.7 - .28 * i, mark);
      }
      return;
    }
    final cy = h * .54;
    final r = math.min(w * .026, h * .19);
    final starflow = look == HyperlaneLook.starflow;
    glow(c, Offset(w / 2, cy), w * .41, r * 1.9, start, .13);
    final rays = Path(), marks = Path();
    for (final sign in [-1.0, 1.0]) {
      final x = w / 2 + sign * r * 3.1;
      rays
        ..moveTo(x, cy)
        ..lineTo(w / 2 + sign * w * .47, cy);
      if (starflow) {
        star(marks, Offset(w / 2 + sign * r * 1.95, cy), r * .39);
      }
    }
    c.drawPath(
      rays,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          [
            start.withValues(alpha: 0),
            start,
            ink.pink,
            ink.pink.withValues(alpha: 0),
          ],
          const [0, .45, .55, 1],
        ),
    );
    if (starflow) {
      star(marks, Offset(w / 2, cy), r * 1.13);
    } else {
      for (var i = -1; i <= 1; i++) {
        final x = w / 2 + i * r * 1.12;
        final d = r * (i == 0 ? 1 : .72);
        marks
          ..moveTo(x, cy - d)
          ..lineTo(x + .68 * r, cy - d)
          ..lineTo(x, cy + d)
          ..lineTo(x - .68 * r, cy + d)
          ..close();
      }
    }
    c.drawPath(
      marks,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(w / 2 - r * 2, 0),
          Offset(w / 2 + r * 2, 0),
          [start, starflow ? const Color(0xfffff6ce) : ink.violet, ink.pink],
          const [0, .5, 1],
        ),
    );
  }

  void _levels(Canvas c, Size s) {
    final flip = look == HyperlaneLook.prismFlip;
    final dx = s.width / _bands;
    final base = s.height * (flip ? .92 : .77);
    final start = flip ? ink.blue : ink.gold;
    final end = ink.pink;
    final bars = Path(), peaks = Path(), reflection = Path();
    for (final (x, color, level) in [
      (.16, start, frame.bass),
      (.50, flip ? ink.violet : start, frame.mid),
      (.84, end, frame.high),
    ]) {
      glow(
        c,
        Offset(s.width * x, base - dx),
        s.width * .37,
        base * .82,
        color,
        .095 + .34 * level,
      );
    }
    for (var i = 0; i < _bands; i++) {
      final x = dx * (i + .5);
      double height(bool peak) => math.max(
        dx * .6,
        (base - dx) * math.min(1, .022 + frame.reach(i, peak: peak) * 1.22),
      );
      final h = height(false);
      if (flip) {
        void sliver(Path path, double y, double h) {
          final cut = math.min(h * .38, dx * .41);
          path.moveTo(x - dx * .33, y);
          path.lineTo(x - dx * .33, y - h + cut);
          path.lineTo(x + dx * .33, y - h);
          path.lineTo(x + dx * .33, y - cut);
          path.close();
        }

        sliver(bars, base, h);
        if (frame.peaks[i] > .02) {
          sliver(peaks, base - height(true) - dx * .47, dx * .40);
        }
      } else {
        final r = Radius.circular(dx * .37);
        bars.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - .37 * dx, base - h, .74 * dx, h),
            r,
          ),
        );
        if (h > dx) {
          reflection.addRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x - .35 * dx, base + dx * .22, .70 * dx, h * .30),
              r,
            ),
          );
        }
      }
    }
    final paint = _ramp(s, start, end);
    c.drawPath(bars, paint);
    if (flip) {
      c.drawPath(peaks, Paint()..color = const Color(0xfff0faff));
      c.drawRect(Rect.fromLTWH(0, base, s.width, .8), paint);
    } else {
      c.drawPath(
        bars,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, base), [
            const Color(0x78fff5e7),
            const Color(0x00fff5e7),
          ]),
      );
      c.drawPath(
        reflection,
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, base), Offset(0, s.height), [
            start.withValues(alpha: .39),
            end.withValues(alpha: 0),
          ]),
      );
    }
    final p = frame.travel;
    final strength =
        math.min(1.0, p * (1 - p) * 8) *
        math.min(1.0, frame.energy * 1.7 + frame.pulse * .5);
    glow(
      c,
      Offset(s.width * p, base),
      dx * 13,
      dx,
      Colors.white,
      .75 * strength,
    );
    glow(c, Offset(s.width * p, base), dx * 4, dx * 3, end, .43 * strength);
  }

  void _bars(Canvas c, Size s, int count) {
    final bars = Path(), caps = Path();
    final dx = s.width / count;
    final width = math.max(.65, dx * .37);
    for (var i = 0; i < count; i++) {
      final k = i * (_bands - 1) ~/ (count - 1);
      final x = dx * (i + .5) - width / 2;
      final height = math.max(.8, s.height * (frame.reach(k) + .008));
      bars.addRect(Rect.fromLTWH(x, s.height - height, width, height));
      if (frame.peaks[k] > .035) {
        final y = s.height * (1 - frame.reach(k, peak: true));
        caps.addRect(Rect.fromLTWH(x, y - 1.8, width, 1.1));
      }
    }
    c.drawPath(
      bars,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height), [
          const Color(0xe0faffff),
          ink.blue.withValues(alpha: .66),
        ]),
    );
    c.drawPath(caps, Paint()..color = const Color(0xe0f7ffff));
  }

  // 细线是频带相对邻域的起伏，并非整首 PCM 波形。
  void _waves(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final grid = Path();
    for (var i = 1; i < 16; i++) {
      grid.moveTo(w * i / 16, 0);
      grid.lineTo(w * i / 16, h);
    }
    for (var i = 1; i < 5; i++) {
      grid.moveTo(0, h * i / 5);
      grid.lineTo(w, h * i / 5);
    }
    c.drawPath(
      grid,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .65
        ..color = const Color(0x1eafcaff),
    );
    final trace = Path(), back = Path(), middle = Path(), front = Path();
    final t = frame.phase;
    final intensity = math.min(1.0, frame.energy * 4.5);
    for (var i = 0; i < _bands; i++) {
      final x = i / (_bands - 1);
      final lo = math.max(0, i - 3), hi = math.min(_bands - 1, i + 3);
      double mean = 0;
      for (var k = lo; k <= hi; k++) {
        mean += frame.levels[k];
      }
      mean /= hi - lo + 1;
      final v = frame.levels[i];
      void point(Path path, double y) {
        final py = h * (1 - y.clamp(.0, 1.0));
        if (i == 0) {
          path.moveTo(0, py);
        } else {
          path.lineTo(w * x, py);
        }
      }

      point(
        trace,
        .62 + (v - mean) * .68 + (frame.peaks[i] - mean) * .18 + (v - .4) * .12,
      );
      point(
        back,
        (.26 +
                .14 * math.cos(10 * x + t * 1.4) +
                .10 * math.sin(19 * x - t * 1.66) +
                .14 * mean) *
            intensity,
      );
      point(
        middle,
        (.24 +
                .093 * math.sin(13 * x - t * 2.04) +
                .067 * math.cos(28 * x + 2 * t) +
                .046 * math.sin(9 * x - t * 3) +
                .31 * mean) *
            intensity,
      );
      point(
        front,
        (.115 +
                .055 * math.cos(x * 16 - t * 1.4) +
                .047 * math.cos(x * 29 + t * 2.95) +
                .043 * math.sin(x * 9 - t * 2.8) +
                .098 * mean) *
            intensity,
      );
    }
    for (final (width, alpha) in [(4.0, .11), (1.1, 1.0)]) {
      c.drawPath(
        trace,
        _ramp(
            s,
            ink.rim.withValues(alpha: alpha),
            ink.blue.withValues(alpha: alpha),
          )
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = width,
      );
    }
    void fill(Path path, Paint paint, {bool contour = false}) {
      if (contour) {
        // 如桌面的波面，在填充之前画同一段曲线，不能把左右边线也描出来。
        final edge = Paint()
          ..shader = paint.shader
          ..style = PaintingStyle.stroke
          ..strokeWidth = .65
          ..color = const Color(0x77ffffff);
        c.save();
        for (var i = 0; i < 3; i++) {
          c.translate(0, -h * .022);
          c.drawPath(path, edge);
        }
        c.restore();
      }
      path.lineTo(w, h);
      path.lineTo(0, h);
      path.close();
      c.drawPath(path, paint);
    }

    fill(
      back,
      _ramp(s, ink.rim.withValues(alpha: .55), ink.blue.withValues(alpha: .52)),
      contour: true,
    );
    fill(middle, _ramp(s, ink.blue, ink.violet), contour: true);
    _bars(c, s, _bands);
    fill(front, _ramp(s, const Color(0xffd9faff), const Color(0xfffff0f9)));
    final sparks = Path();
    for (var i = 0; i < 112; i++) {
      final x = i * .618034 % 1;
      final peak = frame.peaks[(x * (_bands - 1)).floor()];
      if (peak < .18) continue;
      final age = (i * .173 + t * .52) % 1;
      final y = h * math.max(0, 1 - peak * .88 - age * .23);
      sparks
        ..moveTo(x * w, y)
        ..relativeLineTo(0, 1.6 * (1 - age));
    }
    c.drawPath(
      sparks,
      Paint()
        ..color = ink.rim.withValues(alpha: .32 + frame.high * .60)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
  }

  // 九条波纹共用采样点，缓存空间相位，只为每条曲线计算一次时间相位。
  static final _samples = List.generate(49, (i) {
    final u = i / 48;
    return (
      u: u,
      sinA: math.sin(u * 10.5),
      cosA: math.cos(u * 10.5),
      sinB: math.sin(u * 5.2),
      cosB: math.cos(u * 5.2),
    );
  }, growable: false);

  void _wings(Canvas c, Size s) {
    final cx = s.width / 2, cy = s.height / 2, side = coverEdge / 2;
    final rest = side * 1.052;
    final span = cx - rest;
    if (span <= 0 || side <= 0) return;
    final count = (span / 3.2).round().clamp(18, s.width > 490 ? 58 : 29);
    final dx = span / count;
    final amp = side * .98;
    final sparks = Path();
    for (final sign in [-1.0, 1.0]) {
      final color = sign < 0 ? ink.blue : ink.pink;
      double x(double u) => cx + sign * (rest + span * u);
      glow(
        c,
        Offset(x(.14), cy),
        span * .82,
        side * 1.38,
        color,
        .14 + frame.energy * .24 + frame.pulse * .09,
      );
      glow(c, Offset(x(.36), cy), span * .79, side * .16, color, .32);
      double wave(double u, double k) {
        final t = frame.time;
        final a = .38 * math.sin(t * .89 - u * 10.5 + sign * .45 + .62 * k);
        final b = k * .45 * math.cos(t * .57 + 5.2 * u);
        return cy + amp * (a + b) * (1 - .84 * u) * (.80 + frame.mid * .35);
      }

      final lace = Path();
      final phase = frame.time;
      final cosB = math.cos(phase * .57), sinB = math.sin(phase * .57);
      final reach = amp * (.80 + frame.mid * .35);
      for (var j = -4; j <= 4; j++) {
        final k = j / 4;
        final a = phase * .89 + sign * .45 + .62 * k;
        final sinA = math.sin(a) * .38, cosA = math.cos(a) * .38;
        for (final p in _samples) {
          final y =
              cy +
              reach *
                  (1 - .84 * p.u) *
                  (sinA * p.cosA -
                      cosA * p.sinA +
                      k * .45 * (cosB * p.cosB - sinB * p.sinB));
          if (p.u == 0) {
            lace.moveTo(x(0), y);
          } else {
            lace.lineTo(x(p.u), y);
          }
        }
      }
      c.drawPath(
        lace,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .65
          ..color = color.withValues(alpha: .30),
      );
      if (frame.energy <= .001) continue;
      final bars = Path(), peaks = Path();
      for (var i = 0; i < count; i++) {
        final u = (i + .5) / count;
        final k = i * (_bands - 1) ~/ (count - 1);
        final shape =
            (.46 + .54 * math.min(1.0, u * 5.5)) * math.pow(1 - u, .63);
        final offset =
            amp *
            shape *
            sign *
            (.21 + .08 * frame.bass) *
            math.sin(frame.phase * .67 - u * 6);
        final middle = cy + offset;
        double reach(bool peak) =>
            amp *
            shape *
            math.min(1.0, .02 + 1.38 * frame.reach(k, peak: peak));
        final half = math.min(
          amp - offset.abs(),
          math.max(dx * .24, reach(false)),
        );
        bars.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x(u) - dx * .27, middle - half, dx * .54, 2 * half),
            Radius.circular(dx * .27),
          ),
        );
        final peak = math.min(amp - offset.abs(), reach(true) + dx * .88);
        if (u < .92 && frame.peaks[k] > .045 && peak > half + dx * .42) {
          peaks.addRect(
            Rect.fromCenter(
              center: Offset(x(u), middle + sign * peak),
              width: dx * .48,
              height: dx * .35,
            ),
          );
        }
      }
      c.drawPath(
        bars,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(x(0), 0),
            Offset(x(1), 0),
            [
              Color.lerp(color, Colors.white, .36)!,
              color,
              ink.violet.withValues(alpha: .14),
            ],
            const [0, .44, 1],
          ),
      );
      c.drawPath(peaks, Paint()..color = color);
      for (var i = 0; i < 3; i++) {
        final u = (i / 3 + frame.travel) % 1;
        final at = Offset(x(u), wave(u, i - 1.0));
        final strength = math.min(1.0, u * (1 - u) * 5);
        glow(c, at, dx * 8, dx * 1.9, color, .62 * strength);
        star(sparks, at, dx * (.44 + frame.high) * strength);
      }
    }
    c.drawPath(sparks, Paint()..color = const Color(0xeafffdff));
  }

  @override
  bool shouldRepaint(HyperlaneSpectrum old) =>
      old.look != look ||
      old.ink != ink ||
      old.frame != frame ||
      old.coverEdge != coverEdge ||
      old.spine != spine;
}
