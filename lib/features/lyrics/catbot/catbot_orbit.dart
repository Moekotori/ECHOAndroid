import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'catbot_frame.dart';
import 'catbot_tone.dart';

/// 封面圆环：外圈进度表盘、紧贴封面四角的细环和环外一圈左右镜像的径向频谱；
/// 封面底下压着反向慢转的虚线环、辐条与光点，只从封面四边的空隙里露出来，
/// 低频起伏时细环泛起强调色。
///
/// 封面四角收在频谱环之内，频谱整圈可见。几何参照 PC 端 `catbot/orbit.rs`，
/// 线宽和点径按手机像素另定，免得缩小后细到看不见。
class CatbotOrbit extends StatelessWidget {
  const CatbotOrbit({
    super.key,
    required this.frame,
    required this.tone,
    required this.cover,
  });

  final CatbotFrame frame;
  final CatbotTone tone;
  final Widget cover;

  /// 封面半边长占外圈半径的比例；四角落在 0.849 r，正好收在 [hug] 之内。
  static const coverShare = .6;

  /// 贴着封面四角的细环，频谱从它外侧长出。
  static const hug = .872;

  /// 外圈之外留给表盘刻度的宽度。
  static const bezel = 10.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final d = math.min(box.maxWidth, box.maxHeight);
      if (d <= bezel * 2) return const SizedBox.shrink();
      final r = d / 2 - bezel;
      final side = r * coverShare * 2;
      return Center(
        child: SizedBox.square(
          dimension: d,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(painter: _OrbitPainter(frame, tone)),
                ),
              ),
              Container(
                width: side,
                height: side,
                decoration: BoxDecoration(
                  color: tone.bg,
                  boxShadow: [
                    BoxShadow(
                      color: tone.dark ? const Color(0x80000000) : tone.p(.18),
                      offset: Offset(0, side * .045),
                      blurRadius: side * .16,
                      spreadRadius: -side * .05,
                    ),
                  ],
                ),
                child: cover,
              ),
              SizedBox.square(
                dimension: side,
                child: CustomPaint(painter: _CoverMarks(tone)),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.frame, this.tone) : super(repaint: frame);

  final CatbotFrame frame;
  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - CatbotOrbit.bezel;
    final t = tone;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    void ring(double radius, double width, Color color) => canvas.drawCircle(
      c,
      radius,
      stroke
        ..strokeWidth = width
        ..color = color,
    );

    Offset polar(double radius, double angle) =>
        c + Offset(math.cos(angle), math.sin(angle)) * radius;

    void radial(double a, double b, double angle, double width, Color color) =>
        canvas.drawLine(
          polar(a, angle),
          polar(b, angle),
          stroke
            ..strokeWidth = width
            ..strokeCap = StrokeCap.butt
            ..color = color,
        );

    const top = -math.pi / 2;
    final rot = frame.rotation;

    // 封面底下的一层：两道反向慢转的虚线环、24 根辐条和两颗光点，只在封面四边露出一截。
    for (final (radius, speed, dash, gap, color) in [
      (r * .66, -.08, 1.6, 3.4, t.p(.34)),
      (r * .745, .1, 5.5, 6.7, t.i(.2)),
    ]) {
      final count = (radius * math.pi * 2 / (dash + gap)).floor();
      final step = math.pi * 2 / count;
      final sweep = dash / radius;
      final p = Path();
      for (var i = 0; i < count; i++) {
        p.addArc(
          Rect.fromCircle(center: c, radius: radius),
          rot * speed + i * step,
          sweep,
        );
      }
      canvas.drawPath(
        p,
        stroke
          ..strokeWidth = .9
          ..color = color,
      );
    }
    for (var i = 0; i < 24; i++) {
      final a = i * math.pi * 2 / 24 - rot * .05;
      final long = i % 6 == 0;
      radial(
        r * (long ? .79 : .815),
        r * .845,
        a,
        long ? 1.3 : .8,
        long ? t.p(.6) : t.i(.22),
      );
    }
    final secs = frame.shown.inMicroseconds / 1e6;
    for (final (radius, deg, dot, color) in [
      (r * .745, 202.0, 2.4, t.accent),
      (r * .66, 40.0, 1.8, t.p(.7)),
    ]) {
      final a = (deg + secs * 3) * math.pi / 180;
      canvas.drawCircle(polar(radius, a), dot, Paint()..color = color);
    }

    // 贴住封面四角的细环；低频越重，叠上的强调色越宽越亮。
    final hug = r * CatbotOrbit.hug;
    ring(hug, .9, t.i(.2));
    final bass = frame.bass;
    if (bass > .05) ring(hug, .9 + bass * 1.8, t.a(bass * .85));

    // 径向频谱：从正上方往左右两边各铺一段，低音在上；越响越实，冲顶的换强调色。
    final inner = hug + 2.6;
    final reach = r * .975 - inner;
    final bars = frame.orbit;
    final bar = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, r * .014)
      ..strokeCap = StrokeCap.round;
    final low = t.p(.3), mid = t.primary;
    for (var i = 0; i < bars.length; i++) {
      final e = bars[i];
      if (e <= .02) continue;
      bar.color = e < .78 ? Color.lerp(low, mid, e / .78)! : t.accent;
      final a = (i + .5) * math.pi / bars.length;
      final len = math.max(e * reach, 1.2);
      for (final side in const [-1.0, 1.0]) {
        final angle = top + side * a;
        canvas.drawLine(polar(inner, angle), polar(inner + len, angle), bar);
      }
    }

    // 外圈表盘：60 格，每 5 格一个中刻度，四个主刻度；进度弧从正上方顺时针走。
    ring(r, .9, t.p(.16));
    for (var i = 0; i < 60; i++) {
      final a = top + i * math.pi * 2 / 60;
      if (i % 15 == 0) {
        radial(r + 3, r + 9, a, 1.4, t.p(.62));
      } else if (i % 5 == 0) {
        radial(r + 3, r + 6.5, a, .9, t.p(.36));
      } else {
        radial(r + 3, r + 5, a, .7, t.i(.16));
      }
    }
    final progress = frame.duration > Duration.zero ? frame.progress : null;
    if (progress != null) {
      final sweep = progress * math.pi * 2;
      if (progress > 0) {
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: r),
          top,
          sweep,
          false,
          stroke
            ..strokeWidth = 2
            ..strokeCap = StrokeCap.butt
            ..color = t.accent,
        );
      }
      // 菱形游标，外描一圈底色把它和刻度隔开。
      final end = polar(r, top + sweep);
      for (final (half, color) in [(5.0, t.bg), (3.4, t.accent)]) {
        canvas.save();
        canvas.translate(end.dx, end.dy);
        canvas.rotate(top + sweep + math.pi / 4);
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset.zero,
            width: half * 2,
            height: half * 2,
          ),
          Paint()..color = color,
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => old.tone != tone;
}

/// 封面描边和四角的强调色角标。
class _CoverMarks extends CustomPainter {
  const _CoverMarks(this.tone);

  final CatbotTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = tone.p(.22),
    );
    final reach = size.width * .085;
    const w = 2.0;
    final mark = Paint()..color = tone.accent;
    for (final (x, left) in [(0.0, true), (size.width, false)]) {
      for (final (y, topEdge) in [(0.0, true), (size.height, false)]) {
        final hx = left ? x - w / 2 : x - reach;
        final vy = topEdge ? y + w / 2 : y - reach;
        canvas.drawRect(Rect.fromLTWH(hx, y - w / 2, reach + w / 2, w), mark);
        canvas.drawRect(Rect.fromLTWH(x - w / 2, vy, w, reach - w / 2), mark);
      }
    }
  }

  @override
  bool shouldRepaint(_CoverMarks old) => old.tone != tone;
}
