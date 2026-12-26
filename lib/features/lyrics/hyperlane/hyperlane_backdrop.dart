import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/cover_crossfade.dart';
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';
import 'hyperlane_sp.dart';

/// 仅封面或色板变化时重新模糊小图，动态光轨独立重绘。
class HyperlaneBackdrop extends StatelessWidget {
  const HyperlaneBackdrop({
    super.key,
    required this.look,
    required this.ink,
    required this.cover,
    required this.frame,
  });

  final HyperlaneLook look;
  final HyperlaneInk ink;
  final CoverArt cover;
  final HyperlaneFrame frame;

  @override
  Widget build(BuildContext context) {
    final sp = look == HyperlaneLook.hyperlaneSp;
    final prism = look == HyperlaneLook.prismFlip;
    final mirror = look == HyperlaneLook.mirrorPulse;
    final starflow = look == HyperlaneLook.starflow;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox.square(
                      dimension: 96,
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: sp ? 2 : 1.9,
                          sigmaY: sp ? 2 : 1.9,
                          tileMode: ui.TileMode.clamp,
                        ),
                        child: CoverCrossfade(
                          cover: cover,
                          builder: (_, art) =>
                              CoverImage(art, radius: 0, border: false),
                        ),
                      ),
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, .28, .55, .84, 1],
                      colors: [
                        ink.shade.withValues(alpha: sp ? .77 : .65),
                        ink.shade.withValues(alpha: sp ? .77 : .55),
                        ink.shade.withValues(alpha: sp ? .90 : .79),
                        ink.shade.withValues(alpha: sp ? .81 : .94),
                        ink.shade.withValues(alpha: sp ? .78 : .99),
                      ],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(prism ? .73 : -.69, -.48),
                      radius: .92,
                      colors: [
                        (mirror
                                ? ink.blue
                                : prism
                                ? ink.rim
                                : ink.aura)
                            .withValues(alpha: mirror ? .27 : .47),
                        ink.shade.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(
                        prism ? -.75 : .87,
                        starflow ? -.29 : -.46,
                      ),
                      radius: starflow ? .87 : .78,
                      colors: [
                        (sp
                                ? ink.rim
                                : prism
                                ? ink.blue
                                : starflow
                                ? ink.rim
                                : ink.pink)
                            .withValues(alpha: sp ? .23 : .38),
                        ink.shade.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
                if (prism)
                  CustomPaint(painter: _Sky(look, ink, frame, planes: true)),
              ],
            ),
          ),
          if (sp)
            HyperlaneSp(cover: cover, ink: ink, frame: frame)
          else
            RepaintBoundary(
              child: CustomPaint(painter: _Sky(look, ink, frame)),
            ),
          if (prism || starflow)
            LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth > box.maxHeight * 1.09;
                final side = prism ? -1.0 : 1.0;
                return DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: wide ? Alignment(side, 0) : Alignment.topCenter,
                      end: wide
                          ? Alignment(-side * .35, 0)
                          : const Alignment(0, -.58),
                      colors: [
                        ink.shade.withValues(alpha: wide ? .58 : .53),
                        ink.shade.withValues(alpha: 0),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

void glow(
  Canvas c,
  Offset at,
  double rx,
  double ry,
  Color color,
  double alpha,
) {
  if (alpha <= 0 || rx <= 0 || ry <= 0) return;
  c.save();
  c.translate(at.dx, at.dy);
  c.scale(rx, ry);
  c.drawCircle(
    Offset.zero,
    1,
    Paint()
      ..shader = ui.Gradient.radial(Offset.zero, 1, [
        color.withValues(alpha: alpha),
        color.withValues(alpha: 0),
      ]),
  );
  c.restore();
}

void star(Path path, Offset center, double r) {
  final x = center.dx, y = center.dy;
  path.moveTo(x, y - r);
  path.quadraticBezierTo(x + r * .13, y - r * .14, x + r * .85, y);
  path.quadraticBezierTo(x + r * .13, y + r * .14, x, y + r);
  path.quadraticBezierTo(x - r * .13, y + r * .14, x - r * .85, y);
  path.quadraticBezierTo(x - r * .13, y - r * .14, x, y - r);
  path.close();
}

class _Sky extends CustomPainter {
  _Sky(this.look, this.ink, this.frame, {this.planes = false})
    : super(repaint: planes ? null : frame.sky);
  final HyperlaneLook look;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final bool planes;

  // 所有预览和播放页共用固定星位，换尺寸或暂停不会重新随机。
  static final _noise = () {
    final random = math.Random(529);
    return List.generate(175 * 5, (_) => random.nextDouble());
  }();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (planes) {
      _facets(canvas, size);
    } else {
      final prism = look == HyperlaneLook.prismFlip;
      if (prism) _facets(canvas, size);
      _stars(canvas, size, prism);
    }
    canvas.restore();
  }

  void _stars(Canvas c, Size s, bool prism) {
    final dust = Path(), stars = Path();
    final unit = (s.shortestSide / 360).clamp(.72, 1.8);
    final starflow = look == HyperlaneLook.starflow;
    final wide = s.width > s.height * 1.09;
    for (var i = 0; i < (prism ? 90 : 175); i++) {
      final n = i * 5;
      final phase = frame.time * (.26 + _noise[n]) + i * 2.43;
      final x = (_noise[n + 1] + phase * (prism ? .0038 : .0015)) % 1;
      final y = (_noise[n + 2] - phase * (prism ? .012 : .0032)) % 1;
      final p = Offset(x * s.width, y * s.height);
      final overText = switch (look) {
        _ when !wide => y > .44 && y < .73 && x > .10 && x < .90,
        HyperlaneLook.mirrorPulse => y > .41 && y < .80 && x > .20 && x < .80,
        HyperlaneLook.starflow => x > .45 && x < .82 && y > .12 && y < .58,
        _ => x < .50 && y > .12 && y < .58,
      };
      final fade =
          math.min(1.0, math.min(y * 12, (.84 - y) * 7)) * (overText ? .18 : 1);
      final r = unit * (.58 + .37 * math.cos(phase * 1.71)) * fade;
      if (r < .18) continue;
      if (prism && i % 5 == 0) {
        final d = r * (13 + 8 * frame.pulse);
        dust.moveTo(p.dx, p.dy);
        dust.lineTo(p.dx + d * .42, p.dy - d);
        dust.lineTo(p.dx + r, p.dy);
        dust.close();
      } else if (!prism && i % 8 == 0) {
        final color = i.isOdd ? ink.gold : ink.blue;
        glow(c, p, r * 15, r * 15, color, starflow ? .48 : .32);
        if (starflow && i.isEven && y < .45) {
          glow(c, p, r * 21, r * .94, color, .67);
        }
        star(stars, p, r * (3.5 + frame.high));
      } else {
        dust.addOval(Rect.fromCircle(center: p, radius: r));
      }
    }
    c.drawPath(dust, Paint()..color = const Color(0x9efff7e6));
    c.drawPath(stars, Paint()..color = const Color(0xe6fffcf2));
  }

  void _facets(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final tall = w <= h * 1.09;
    final origin = w * (tall ? .51 : .74);
    final unit = math.min(w * .48, h * .42);
    final slope = tall ? .37 : .49;
    final centerY = h * (tall ? .29 : .42);
    final glints = Path();
    var i = 0;
    for (final (offset, width, tone) in [
      (-1.35, .26, ink.violet),
      (-1.08, .22, ink.blue),
      (-.82, .50, ink.violet),
      (-.20, .78, ink.blue),
      (.56, .32, ink.pink),
      (.90, .11, ink.gold),
      (1.03, .5, ink.violet),
    ]) {
      final x = origin + offset * unit;
      final a = Offset(x + centerY * slope, 0);
      final b = Offset(a.dx - h * slope, h);
      final end = tall ? .65 : 1.0;
      if (!planes) {
        final t = frame.time * .26 + frame.phase * .02 + 1.73 * i++;
        final p = Offset.lerp(a, b, end * (.46 + .39 * math.sin(t)))!;
        if (!tall && p.dx < w * .51 || tall && p.dy > h * .46) continue;
        final light = .55 + math.cos(t) * .25 + frame.pulse * .17;
        glow(c, p, unit * .34, unit * .26, tone, .44 * light);
        glow(c, p, unit * .24, 1.6, Colors.white, .84 * light);
        star(glints, p, unit * .031 * light);
        continue;
      }
      final d = Offset(width * unit, 0);
      final path = Path()..addPolygon([a, a + d, b + d, b], true);
      c.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.linear(
            a,
            b,
            [
              tone.withValues(alpha: .11),
              tone.withValues(alpha: .43),
              tone.withValues(alpha: 0),
            ],
            [0, .22, end],
          ),
      );
      c.drawLine(
        a,
        b,
        Paint()
          ..strokeWidth = .85
          ..shader = ui.Gradient.linear(
            a,
            b,
            [
              tone.withValues(alpha: .27),
              Colors.white.withValues(alpha: .63),
              tone.withValues(alpha: 0),
            ],
            [0, .21, end],
          ),
      );
    }
    if (!planes) c.drawPath(glints, Paint()..color = const Color(0xd4ffffff));
  }

  @override
  bool shouldRepaint(_Sky old) =>
      old.planes != planes ||
      old.look != look ||
      old.ink != ink ||
      old.frame != frame;
}
