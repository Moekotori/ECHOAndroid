import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// ECHO 自绘图标：品牌回声标志与曲库书脊。按 24 网格绘制。
class EchoGlyph extends StatelessWidget {
  const EchoGlyph.echo({super.key, required this.color, this.size = 24})
    : _kind = 0;
  const EchoGlyph.library({super.key, required this.color, this.size = 24})
    : _kind = 1;

  final Color color;
  final double size;
  final int _kind;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(_kind, color),
  );
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.kind, this.color);
  final int kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    if (kind == 0) {
      canvas.drawCircle(const Offset(7, 12), 2.6, Paint()..color = color);
      void arc(double cx, double r, double half) => canvas.drawArc(
        Rect.fromCircle(center: Offset(cx, 12), radius: r),
        -half,
        half * 2,
        false,
        stroke,
      );
      arc(7.23, 6.2, math.asin(4.4 / 6.2));
      arc(8.09, 10.4, math.asin(7.4 / 10.4));
    } else {
      canvas
        ..drawLine(const Offset(5, 4.5), const Offset(5, 19.5), stroke)
        ..drawLine(const Offset(9.5, 4.5), const Offset(9.5, 19.5), stroke)
        ..drawLine(const Offset(13.8, 5.2), const Offset(18.6, 19.5), stroke);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.kind != kind || old.color != color;
}
