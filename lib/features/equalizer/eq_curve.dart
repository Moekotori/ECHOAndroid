import 'dart:math' as math;
import 'dart:ui';

import '../settings/equalizer_presets.dart';

final _lo = math.log(22) / math.ln10;
final _hi = math.log(22000) / math.ln10;

/// 频段中心在 22 Hz–22 kHz 对数轴上的位置，0 到 1。
double eqBandFraction(int band) =>
    (math.log(eqBands[band]) / math.ln10 - _lo) / (_hi - _lo);

/// 离横向位置 [fraction] 最近的频段。
int eqBandNear(double fraction) {
  var best = 0;
  for (var i = 1; i < eqBands.length; i++) {
    if ((eqBandFraction(i) - fraction).abs() <
        (eqBandFraction(best) - fraction).abs()) {
      best = i;
    }
  }
  return best;
}

/// 穿过十个频段点的平滑曲线，两端水平延伸到 [rect] 边缘。
/// [y] 把增益换算成纵坐标。
Path eqCurvePath(List<double> gains, Rect rect, double Function(double) y) {
  final pts = [
    Offset(rect.left, y(gains.first)),
    for (var i = 0; i < gains.length; i++)
      Offset(rect.left + eqBandFraction(i) * rect.width, y(gains[i])),
    Offset(rect.right, y(gains.last)),
  ];
  return _monotone(pts);
}

/// 缩略图用：曲线按 ±[eqMaxGain] 映射到 [rect] 的上下边。
Path eqThumbPath(List<double> gains, Rect rect) => eqCurvePath(
  gains,
  rect,
  (g) =>
      rect.center.dy -
      g.clamp(-eqMaxGain, eqMaxGain) / eqMaxGain * rect.height / 2,
);

/// Fritsch–Carlson 单调三次插值：相邻两段同高时不会凸出或凹下。
Path _monotone(List<Offset> p) {
  final n = p.length;
  final d = [
    for (var i = 0; i < n - 1; i++)
      (p[i + 1].dy - p[i].dy) / math.max(1e-6, p[i + 1].dx - p[i].dx),
  ];
  final m = List<double>.filled(n, 0);
  m[0] = d.first;
  m[n - 1] = d.last;
  for (var i = 1; i < n - 1; i++) {
    m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
  }
  for (var i = 0; i < n - 1; i++) {
    if (d[i] == 0) {
      m[i] = m[i + 1] = 0;
      continue;
    }
    final a = m[i] / d[i], b = m[i + 1] / d[i];
    final h = a * a + b * b;
    if (h > 9) {
      final t = 3 / math.sqrt(h);
      m[i] = t * a * d[i];
      m[i + 1] = t * b * d[i];
    }
  }
  final path = Path()..moveTo(p.first.dx, p.first.dy);
  for (var i = 0; i < n - 1; i++) {
    final dx = (p[i + 1].dx - p[i].dx) / 3;
    path.cubicTo(
      p[i].dx + dx,
      p[i].dy + m[i] * dx,
      p[i + 1].dx - dx,
      p[i + 1].dy - m[i + 1] * dx,
      p[i + 1].dx,
      p[i + 1].dy,
    );
  }
  return path;
}
