import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 主题的页面底纹：两色沿 [angle] 铺开，可再从左上角斜着透进一层 [light]。
/// 角度沿用 PC 端（CSS 语义：0° 朝上，90° 朝右，180° 自上而下）。
@immutable
class ThemeWash {
  const ThemeWash(
    this.from,
    this.to, {
    this.angle = 180,
    this.light,
    this.middle,
  });

  final Color from, to;
  final double angle;
  final Color? light, middle;

  /// 整块底纹的平均色，给需要单色的地方（遮罩、状态栏）用。
  Color get mid => middle ?? Color.lerp(from, to, .5)!;

  LinearGradient get gradient {
    final r = angle * math.pi / 180;
    final dir = Alignment(math.sin(r), -math.cos(r));
    return LinearGradient(begin: -dir, end: dir, colors: [from, ?middle, to]);
  }

  /// PC 端在渐变主题上叠的斜向晕光：35°，起点 68% 不透明，72% 处淡尽。
  LinearGradient? get glow {
    final c = light;
    if (c == null) return null;
    const r = 35 * math.pi / 180;
    final dir = Alignment(math.sin(r), -math.cos(r));
    return LinearGradient(
      begin: -dir,
      end: dir,
      colors: [c.withValues(alpha: .68), c.withValues(alpha: 0)],
      stops: const [0, .72],
    );
  }

  /// 把底纹画进 [rect]。
  void paint(Canvas canvas, Rect rect) {
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    final g = glow;
    if (g != null) {
      canvas.drawRect(rect, Paint()..shader = g.createShader(rect));
    }
  }

  /// 明暗切换时平滑过渡；一侧没有底纹时按纯色 [flatA]/[flatB] 补齐。
  static ThemeWash? lerp(
    ThemeWash? a,
    ThemeWash? b,
    double t,
    Color flatA,
    Color flatB,
  ) {
    if (a == null && b == null) return null;
    final x = a ?? ThemeWash(flatA, flatA, angle: b!.angle);
    final y = b ?? ThemeWash(flatB, flatB, angle: x.angle);
    Color? light;
    if (x.light != null || y.light != null) {
      light = Color.lerp(
        x.light ?? (x.light ?? y.light)!.withValues(alpha: 0),
        y.light ?? x.light!.withValues(alpha: 0),
        t,
      );
    }
    return ThemeWash(
      Color.lerp(x.from, y.from, t)!,
      Color.lerp(x.to, y.to, t)!,
      angle: x.angle + (y.angle - x.angle) * t,
      light: light,
      middle: x.middle == null && y.middle == null
          ? null
          : Color.lerp(x.mid, y.mid, t),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThemeWash &&
      other.from == from &&
      other.to == to &&
      other.angle == angle &&
      other.middle == middle &&
      other.light == light;

  @override
  int get hashCode => Object.hash(from, to, angle, light, middle);
}

/// 选中标签下的小标记，形状随主题。都画在 22 × 6 的框里。
enum ThemeMark { zigzag, meter, wave, cursor, dimension, seal, springChime }

/// 带专属标记的主题额外的颜色：进度双色、选中底带、收藏色和标签标记。
@immutable
class ThemeDecor {
  const ThemeDecor({
    required this.progress,
    required this.selected,
    required this.like,
    required this.mark,
    required this.shape,
  });

  /// 已播部分从起点到播放头的两色。
  final (Color, Color) progress;

  /// 选中标签的底带，左到右。
  final (Color, Color) selected;
  final Color like, mark;
  final ThemeMark shape;

  static ThemeDecor? lerp(ThemeDecor? a, ThemeDecor? b, double t) {
    if (a == null || b == null || a.shape != b.shape) return t < .5 ? a : b;
    Color l(Color x, Color y) => Color.lerp(x, y, t)!;
    return ThemeDecor(
      progress: (
        l(a.progress.$1, b.progress.$1),
        l(a.progress.$2, b.progress.$2),
      ),
      selected: (
        l(a.selected.$1, b.selected.$1),
        l(a.selected.$2, b.selected.$2),
      ),
      like: l(a.like, b.like),
      mark: l(a.mark, b.mark),
      shape: a.shape,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThemeDecor &&
      other.progress == progress &&
      other.selected == selected &&
      other.like == like &&
      other.mark == mark &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(progress, selected, like, mark, shape);
}

/// 照 PC 端的笔画画出主题标记：以 [center] 为中，最低点落在 [bottom]，按 [scale] 缩放。
void paintThemeMark(
  Canvas canvas,
  ThemeMark shape,
  Color color, {
  required double center,
  required double bottom,
  double scale = 1,
}) {
  const w = 22.0, h = 6.0;
  canvas.save();
  canvas.translate(center - w * scale / 2, bottom - h * scale);
  canvas.scale(scale);
  final top = 1.0, low = h - 1;
  void stroke(double width, List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  void block(double x, double width, double height, [double alpha = 1]) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, h - height, width, height),
        const Radius.circular(.6),
      ),
      Paint()..color = color.withValues(alpha: color.a * alpha),
    );
  }

  switch (shape) {
    case ThemeMark.springChime:
      stroke(2, [const Offset(2, 3), const Offset(20, 3)]);
    case ThemeMark.zigzag:
      stroke(1.8, [
        for (var i = 0; i <= 6; i++) Offset(w / 6 * i, i.isOdd ? top : low),
      ]);
    case ThemeMark.meter:
      const heights = [2.0, 2.5, 3.2, 4.0, 5.0, 6.0];
      for (var i = 0; i < heights.length; i++) {
        block(i * 3.0, 2, heights[i]);
      }
      block(20, 2, 6, .55);
    case ThemeMark.wave:
      stroke(1.6, [
        for (var i = 0; i <= 22; i++)
          Offset(
            w * i / 22,
            low - (math.sin(i / 22 * 2 * math.pi * 1.25) * .5 + .5) * (h - 2),
          ),
      ]);
    case ThemeMark.cursor:
      for (var i = 0; i < 3; i++) {
        block(i * 5.0, 4, 2, .6);
      }
      block(16, 5, 6);
    case ThemeMark.dimension:
      block(0, 1.5, 6);
      block(20.5, 1.5, 6);
      block(1.5, 19, 1.5);
    case ThemeMark.seal:
      block(0, 5, 2, .5);
      block(5, 4, 1.5, .36);
      block(9, 3, 1, .22);
      block(16, 6, 6);
  }
  canvas.restore();
}
