import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 回声揭开：一道圈从某点扩散，圈内透出底下的界面。
/// 冷启动开场和首次引导结束都用它，两处手感一致。
abstract final class EchoReveal {
  /// 从 [center] 出发铺满 [size] 需要的半径。
  static double reach(Size size, Offset center) => [
    Offset.zero,
    Offset(size.width, 0),
    Offset(0, size.height),
    Offset(size.width, size.height),
  ].map((p) => (p - center).distance).reduce(math.max);
}

/// 整屏减去圆心在 [center] 的圆：圈内透出底下的应用。
class EchoHole extends CustomClipper<Path> {
  EchoHole(this.center, this.radius);
  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) {
    final path = Path()..addRect(Offset.zero & size);
    if (radius <= 0) return path;
    return path
      ..addOval(Rect.fromCircle(center: center, radius: radius))
      ..fillType = PathFillType.evenOdd;
  }

  @override
  bool shouldReclip(EchoHole old) =>
      old.center != center || old.radius != radius;
}

/// 回声的波前：沿开口边缘的一道细圈，走得越远越淡，内侧再拖一道更淡的余波。
/// [fade] 是扩散进度 0–1。
class EchoWavefront extends CustomPainter {
  EchoWavefront({
    required this.center,
    required this.radius,
    required this.fade,
    required this.color,
  });

  final Offset center;
  final double radius, fade;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (fade <= 0 || fade >= 1) return;
    final alpha = math.min(1.0, fade * 8) * (1 - fade);
    for (final (lag, strength, width) in [(0.0, .34, 1.6), (.12, .14, 1.0)]) {
      final r = radius * (1 - lag);
      if (r <= 0) continue;
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color.withValues(alpha: strength * alpha),
      );
    }
  }

  @override
  bool shouldRepaint(EchoWavefront old) =>
      old.radius != radius ||
      old.fade != fade ||
      old.color != color ||
      old.center != center;
}
