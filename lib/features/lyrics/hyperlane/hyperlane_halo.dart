import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'hyperlane_backdrop.dart' show glow, star;
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';

/// 随封面缩放的光环。直通、暂停和减少动效时仍保留完整的静态构图。
class HyperlaneHalo extends CustomPainter {
  HyperlaneHalo(this.look, this.ink, this.frame, this.edge)
    : super(repaint: frame.sky);

  final HyperlaneLook look;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final double edge;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || edge <= 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    switch (look) {
      case HyperlaneLook.starflow:
        _orbit(canvas, size);
      case HyperlaneLook.mirrorPulse:
        if (size.height >= edge * 1.4) _echoes(canvas);
      case HyperlaneLook.prismFlip:
      case HyperlaneLook.hyperlaneSp:
        break;
    }
    canvas.restore();
  }

  // 不同轨道共用一个倾角，流星沿椭圆切线拖出渐隐尾迹。
  void _orbit(Canvas c, Size size) {
    // 光晕在画布内衰减到透明，否则横屏分栏和短屏会露出矩形的剪裁边。
    final half = size.center(Offset.zero);
    glow(
      c,
      Offset(-.40 * edge, -.11 * edge),
      math.min(edge * .55, half.dx - .40 * edge),
      math.min(edge * .62, half.dy - .11 * edge),
      ink.gold,
      .32 + frame.bass * .18,
    );
    glow(
      c,
      Offset(.40 * edge, .11 * edge),
      math.min(edge * .55, half.dx - .40 * edge),
      math.min(edge * .62, half.dy - .11 * edge),
      ink.pink,
      .33 + frame.mid * .19,
    );
    c.rotate(-.37);
    final line = Paint()..style = PaintingStyle.stroke;
    final stars = Path();
    for (var i = 0; i < 3; i++) {
      final rx = edge * (.675 + i * .055);
      final ry = edge * (.34 + i * .062);
      final oval = Rect.fromLTRB(-rx, -ry, rx, ry);
      final color = i == 0
          ? ink.gold
          : i == 1
          ? ink.pink
          : ink.violet;
      line
        ..strokeWidth = i == 0 ? .9 : .65
        ..shader = ui.Gradient.linear(
          oval.centerLeft,
          oval.centerRight,
          [
            ink.gold.withValues(alpha: .52 - .09 * i),
            color.withValues(alpha: .10),
            color.withValues(alpha: .5 - .10 * i),
          ],
          const [0, .5, 1],
        );
      c.drawOval(oval, line);
      final t = frame.time * (.22 - .028 * i) + i * .57 - .49;
      for (final angle in [t, t + math.pi + .21]) {
        Offset point(double t) => Offset(rx * math.cos(t), ry * math.sin(t));
        final p = point(angle);
        final start = point(angle - .69);
        final light = p.dx < 0 ? ink.gold : color;
        c.drawArc(
          oval,
          angle - .69,
          .69,
          false,
          line
            ..strokeWidth = 1.25
            ..shader = ui.Gradient.linear(
              start,
              p,
              [light.withValues(alpha: 0), light, Colors.white],
              const [0, .84, 1],
            ),
        );
        final x = p.dx * math.cos(.37) + p.dy * math.sin(.37);
        final y = p.dy * math.cos(.37) - p.dx * math.sin(.37);
        final radius = math.min(
          edge * .071,
          math.min(half.dx - x.abs(), half.dy - y.abs()),
        );
        glow(c, p, radius, radius, light, .64);
        star(stars, p, edge * (.014 + .012 * frame.high));
      }
    }
    c.drawPath(stars, Paint()..color = const Color(0xfffff7db));
  }

  void _echoes(Canvas c) {
    final r = edge * .68;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..shader = ui.Gradient.linear(
        Offset(-r, 0),
        Offset(r, 0),
        [ink.blue, ink.violet, ink.pink],
        const [0, .5, 1],
      );
    // 实线和断弧只经过封面上下方，左右留给真实的声道频谱。
    final ticks = Path();
    for (final direction in [-1.0, 1.0]) {
      final y = direction * math.pi / 2;
      for (var i = 0; i < 3; i++) {
        final radius = edge * (.576 + i * .061 + frame.pulse * .011);
        final a = .88 - .09 * i;
        c.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: radius),
          y - a,
          2 * a,
          false,
          line
            ..strokeWidth = i == 0 ? 1.1 : .75
            ..color = Colors.white.withValues(alpha: .44 - .13 * i),
        );
      }
      for (var i = -16; i <= 16; i++) {
        final angle = y + i * .043;
        final from = edge * .65;
        final to = from + edge * (i % 4 == 0 ? .024 : .009);
        ticks
          ..moveTo(from * math.cos(angle), from * math.sin(angle))
          ..lineTo(to * math.cos(angle), to * math.sin(angle));
      }
      final t = y + .62 * math.sin(frame.phase * .43);
      final p = Offset(math.cos(t), math.sin(t)) * (edge * .576);
      final tint = p.dx < 0 ? ink.blue : ink.pink;
      glow(c, p, edge * .14, edge * .053, tint, .58);
      c.drawCircle(p, edge * .008, Paint()..color = Colors.white);
    }
    c.drawPath(
      ticks,
      line
        ..color = const Color(0x88ffffff)
        ..strokeWidth = .85,
    );
  }

  @override
  bool shouldRepaint(HyperlaneHalo old) =>
      old.edge != edge ||
      old.look != look ||
      old.frame != frame ||
      old.ink != ink;
}
