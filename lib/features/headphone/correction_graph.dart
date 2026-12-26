import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';


import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import 'correction_motion.dart';
import 'correction_response.dart';
import 'headphone_pick.dart';

const _range = 12.0;
const _padX = 4.0;
const _labelH = 18.0;

/// 校正曲线主图：对数频率轴、±12 dB，曲线上下各一层渐变填充并带柔光，
/// 各段滤波器的中心落一个小点，对照曲线用虚线叠在下面。
///
/// 横向拖动或长按后移动，可以扫看任一频率上的校正量。
class CorrectionGraph extends StatelessWidget {
  const CorrectionGraph({
    super.key,
    required this.motion,
    required this.accent,
    this.height = 168,
    this.haptics = true,
  });

  final CorrectionMotion motion;
  final Color accent;
  final double height;
  final bool haptics;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      double at(Offset p) =>
          ((p.dx - _padX) / (box.maxWidth - _padX * 2)).clamp(0.0, 1.0);
      void start(Offset p) {
        if (haptics) EchoHaptics.selectionClick(context);
        motion.setScrub(at(p));
      }

      void end([_]) => motion.setScrub(null);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => start(d.localPosition),
        onHorizontalDragUpdate: (d) => motion.setScrub(at(d.localPosition)),
        onHorizontalDragEnd: end,
        onHorizontalDragCancel: end,
        onLongPressStart: (d) => start(d.localPosition),
        onLongPressMoveUpdate: (d) => motion.setScrub(at(d.localPosition)),
        onLongPressEnd: end,
        onLongPressCancel: end,
        child: RepaintBoundary(
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: CustomPaint(
              painter: _GraphPainter(motion, EchoColors.of(context), accent),
            ),
          ),
        ),
      );
    },
  );
}

class _GraphPainter extends CustomPainter {
  _GraphPainter(this.m, this.c, this.accent) : super(repaint: m);
  final CorrectionMotion m;
  final EchoColors c;
  final Color accent;

  static final _labels = <(String, Color), TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    final left = _padX, right = size.width - _padX;
    final top = 6.0, bottom = size.height - _labelH;
    double x(double f) => left + f * (right - left);
    double y(double db) =>
        top +
        (1 - (db.clamp(-_range - 1.5, _range + 1.5) + _range) / (_range * 2)) *
            (bottom - top);
    final zero = y(0);

    final grid = Paint()
      ..color = c.line
      ..strokeWidth = 1;
    for (final f in const <double>[
      50,
      100,
      200,
      500,
      1000,
      2000,
      5000,
      10000,
    ]) {
      final gx = x(correctionFrequencyFraction(f));
      canvas.drawLine(Offset(gx, top), Offset(gx, bottom), grid);
    }
    for (final db in const [-_range / 2, _range / 2]) {
      canvas.drawLine(Offset(left, y(db)), Offset(right, y(db)), grid);
    }
    canvas.drawLine(
      Offset(left, zero),
      Offset(right, zero),
      Paint()
        ..color = c.hair
        ..strokeWidth = 1,
    );

    for (final (f, t) in const [
      (20.0, '20'),
      (100.0, '100'),
      (1000.0, '1k'),
      (10000.0, '10k'),
    ]) {
      final tp = _label(t, c.fg3);
      final lx = f == 20 ? left : x(correctionFrequencyFraction(f)) - 6;
      tp.paint(canvas, Offset(lx, size.height - tp.height));
    }
    for (final db in const [_range / 2, -_range / 2]) {
      final tp = _label(db > 0 ? '+6' : '−6', c.fg3);
      tp.paint(
        canvas,
        Offset(right - tp.width, y(db) + (db > 0 ? -tp.height - 1 : 1)),
      );
    }

    final ink = Color.lerp(c.fg3, accent, m.lit)!;
    if (m.ghost case final ghost? when m.ghostAlpha > .01) {
      _dashed(
        canvas,
        _path(ghost, x, y),
        Paint()
          ..color = c.fg3.withValues(alpha: .9 * m.ghostAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }

    final curve = _path(m.shown, x, y);
    final area = Path.from(curve)
      ..lineTo(right, zero)
      ..lineTo(left, zero)
      ..close();
    final fill = .16 * m.lit + .04;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, zero))
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ink.withValues(alpha: fill),
              ink.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTRB(0, y(_range), 0, zero)),
      )
      ..restore()
      ..save()
      ..clipRect(Rect.fromLTRB(0, zero, size.width, size.height))
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ink.withValues(alpha: 0),
              ink.withValues(alpha: fill),
            ],
          ).createShader(Rect.fromLTRB(0, zero, 0, y(-_range))),
      )
      ..restore();
    // 柔光：同一条线加粗后模糊，点亮时才有。
    if (m.lit > .05) {
      canvas.drawPath(
        curve,
        Paint()
          ..color = ink.withValues(alpha: .32 * m.lit)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
      );
    }
    canvas.drawPath(
      curve,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // 滤波器中心的小点，曲线停稳后浮现。
    final dots = m.settle * (.35 + .65 * m.lit) * (1 - m.scrub * .6);
    if (dots > .01) {
      final halo = Paint()..color = c.surface.withValues(alpha: dots);
      final dot = Paint()..color = ink.withValues(alpha: dots);
      for (final f in m.markers) {
        final p = Offset(x(f), y(_valueAt(m.shown, f)));
        canvas
          ..drawCircle(p, 4.4, halo)
          ..drawCircle(p, 2.8, dot);
      }
    }

    if (m.scrub > .01) _scrubber(canvas, size, x, y, top, bottom, ink);
  }

  /// 扫看指示：上下渐隐的竖线、曲线上的圆点和顶部读数。
  void _scrubber(
    Canvas canvas,
    Size size,
    double Function(double) x,
    double Function(double) y,
    double top,
    double bottom,
    Color ink,
  ) {
    final a = m.scrub;
    final o = a.clamp(0.0, 1.0);
    final sx = x(m.scrubX);
    final value = _valueAt(m.shown, m.scrubX);
    final p = Offset(sx, y(value));
    canvas
      ..drawRect(
        Rect.fromLTWH(sx - .5, top, 1, bottom - top),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.fg.withValues(alpha: 0),
              c.fg.withValues(alpha: .4 * o),
              c.fg.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTWH(0, top, 1, bottom - top)),
      )
      ..drawCircle(p, 15 * a, Paint()..color = ink.withValues(alpha: .12 * o))
      ..drawCircle(p, 6.5 * a, Paint()..color = ink)
      ..drawCircle(p, 2.5 * o, Paint()..color = c.bg);

    final hz = 20 * math.pow(1000, m.scrubX).toDouble();
    final tp = TextPainter(
      text: TextSpan(
        style: TextStyle(
          fontSize: 11.5,
          height: 1.2,
          color: c.bg.withValues(alpha: o),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        children: [
          TextSpan(
            text: formatHz(hz),
            style: TextStyle(color: c.bg.withValues(alpha: .7 * o)),
          ),
          TextSpan(
            text: '  ${formatDb(value)}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = tp.width + 18, h = tp.height + 10;
    // 读数放在圆点上方；曲线太靠上时放到下方。
    final above = p.dy - 18 - h > top;
    final bx = (sx - w / 2).clamp(0.0, size.width - w);
    final by = above ? p.dy - 18 - h : p.dy + 18;
    canvas
      ..save()
      ..translate(bx + w / 2, by + h / 2)
      ..scale(.8 + .2 * a)
      ..translate(-(bx + w / 2), -(by + h / 2))
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, by, w, h),
          Radius.circular(h / 2),
        ),
        Paint()..color = c.fg.withValues(alpha: o),
      );
    tp.paint(canvas, Offset(bx + 9, by + 5));
    canvas.restore();
  }

  /// 横向位置 [f]（0–1）上的曲线值，在取样点之间线性插值。
  static double _valueAt(List<double> values, double f) {
    final pos = f.clamp(0.0, 1.0) * (values.length - 1);
    final i = pos.floor().clamp(0, values.length - 2);
    final t = pos - i;
    return values[i] + (values[i + 1] - values[i]) * t;
  }

  static TextPainter _label(String text, Color color) => _labels.putIfAbsent(
    (text, color),
    () => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 10, color: color, height: 1.2),
      ),
      textDirection: TextDirection.ltr,
    )..layout(),
  );

  static void _dashed(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 7) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + 3.5, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_GraphPainter old) =>
      old.m != m || old.c != c || old.accent != accent;
}

Path _path(
  List<double> values,
  double Function(double) x,
  double Function(double) y,
) {
  final path = Path()..moveTo(x(0), y(values.first));
  for (var i = 1; i < values.length; i++) {
    path.lineTo(x(correctionFraction(i)), y(values[i]));
  }
  return path;
}

/// 列表行里的缩略曲线，纵向按自身幅度缩放。
class CorrectionSpark extends StatelessWidget {
  const CorrectionSpark({
    super.key,
    required this.values,
    required this.color,
    this.width = 72,
    this.height = 28,
  });

  final List<double>? values;
  final Color color;
  final double width, height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: values == null
        ? null
        : RepaintBoundary(
            child: CustomPaint(painter: _SparkPainter(values!, color)),
          ),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final peak = values.fold<double>(3, (m, v) => math.max(m, v.abs()));
    final half = size.height / 2 - 1.5;
    double x(double f) => f * size.width;
    double y(double db) => size.height / 2 - db / peak * half;
    final curve = _path(values, x, y);
    final area = Path.from(curve)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height / 2)
      ..close();
    canvas
      ..drawPath(area, Paint()..color = color.withValues(alpha: .1))
      ..drawPath(
        curve,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round,
      );
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      !identical(old.values, values) || old.color != color;
}
