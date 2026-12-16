import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

/// ECHO 字标：几何单线字母（E、开口的 C、H、正圆 O），O 的右侧向外漾出两道声波弧，
/// 与底栏「•))」字形同源，把「回声」画进字标里。
///
/// [trace] 从 0 到 1 时四个字母依次描出；为空时字母直接画全。
/// [reveal] 从 0 到 1 时声波依次从 O 的边缘扩散到位；为空时直接画完成状态。
/// [pulse] 从 0 到 1 循环时，两道声波由内向外依次亮一下，像声音正在传出去。
/// [touch] 给出手指按在字母上的形态，由 `TouchableWordmark` 逐帧更新。
class EchoWordmark extends StatelessWidget {
  const EchoWordmark({
    super.key,
    required this.color,
    this.waveColor,
    this.height = 22,
    this.reveal,
    this.trace,
    this.pulse,
    this.touch,
  });

  final Color color;

  /// 声波弧的颜色，默认与字母同色。
  final Color? waveColor;

  /// 字母高度（逻辑像素），笔画粗细与字距按它缩放。
  final double height;
  final Animation<double>? reveal, trace, pulse;
  final WordmarkTouch? touch;

  /// 声波伸出字母右缘的宽度。需要让字母本身居中时，在左侧补上同样的留白。
  static double tailFor(double height) => _WordmarkPainter.tailFor(height);

  /// 字标内横坐标 [dx] 落在第几个字母上（0–3）。字距对半分给两侧，
  /// 左右留白和声波算作最近的字母。
  static int letterAt(double height, double dx) =>
      _WordmarkPainter.letterAt(height, dx);

  /// O 的圆心在字标内的位置，声波从这里漾出。
  static Offset ringCenterFor(double height) =>
      _WordmarkPainter.ringCenterFor(height);

  @override
  Widget build(BuildContext context) {
    final size = _WordmarkPainter.sizeFor(height);
    final reveal = this.reveal, trace = this.trace, pulse = this.pulse;
    Widget paint() => CustomPaint(
      size: size,
      painter: _WordmarkPainter(
        color: color,
        waveColor: waveColor ?? color,
        height: height,
        reveal: reveal?.value ?? 1,
        trace: trace?.value ?? 1,
        pulse: pulse?.value ?? 0,
        touch: touch,
      ),
    );
    return Semantics(
      label: 'ECHO',
      excludeSemantics: true,
      child: reveal == null && trace == null && pulse == null
          ? paint()
          : AnimatedBuilder(
              animation: Listenable.merge([reveal, trace, pulse]),
              builder: (context, _) => paint(),
            ),
    );
  }
}

class _WordmarkPainter extends CustomPainter {
  _WordmarkPainter({
    required this.color,
    required this.waveColor,
    required this.height,
    required this.reveal,
    required this.trace,
    required this.pulse,
    this.touch,
  }) : super(repaint: touch);

  final Color color, waveColor;
  final double height, reveal, trace, pulse;
  final WordmarkTouch? touch;

  static double _stroke(double h) => h * .155;
  static double _gap(double h) => h * .36;

  // 各字母宽度占字高的比例。
  static const _e = .6, _c = .96, _h = .78, _o = 1.0;
  static const _widths = [_e, _c, _h, _o];

  // 按到底时字母下沉的距离（占字高）和缩小的比例。
  static const _sink = .09, _shrink = .07;

  /// 两道声波的半径增量（相对 O 的半径）。
  static const _waves = [.62, 1.2];

  // 描线时每个字母占整段进度的比例，以及相邻字母出发的间隔。
  static const _letterSpan = .52, _letterStep = .16;

  /// O 的右缘到最外一道声波外缘。
  static double tailFor(double h) {
    final s = _stroke(h);
    return (h / 2 - s / 2) * _waves.last + s / 2;
  }

  static Size sizeFor(double h) =>
      Size((_e + _c + _h + _o) * h + _gap(h) * 3 + tailFor(h), h);

  static Offset ringCenterFor(double h) =>
      Offset((_e + _c + _h) * h + _gap(h) * 3 + h / 2, h / 2);

  static int letterAt(double h, double dx) {
    var right = -_gap(h) / 2;
    for (final (i, w) in _widths.indexed) {
      right += w * h + _gap(h);
      if (dx < right) return i;
    }
    return _widths.length - 1;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final h = height;
    final s = _stroke(h);
    final g = _gap(h);
    final top = s / 2, bottom = h - s / 2, mid = h / 2;
    final ink = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    var x = s / 2;
    // 每个字母所占格子的中心，按压和回声都绕它缩放。
    final centers = <double>[];
    var left = 0.0;
    for (final w in _widths) {
      centers.add(left + w * h / 2);
      left += w * h + g;
    }
    final press = touch?.press;

    // E：竖笔加三横，中横略短。
    final e = _e * h - s;
    final letterE = Path()
      ..moveTo(x + e, top)
      ..lineTo(x, top)
      ..lineTo(x, bottom)
      ..lineTo(x + e, bottom)
      ..moveTo(x, mid)
      ..lineTo(x + e * .8, mid);
    x += _e * h + g;

    // C：右侧开口约 80° 的圆弧，从上端起笔。
    final r = h / 2 - s / 2;
    const open = 40 * math.pi / 180;
    final letterC = Path()
      ..addArc(
        Rect.fromCircle(center: Offset(x - s / 2 + _c * h / 2, mid), radius: r),
        -open,
        -(2 * math.pi - 2 * open),
      );
    x += _c * h + g;

    // H
    final hw = _h * h - s;
    final letterH = Path()
      ..moveTo(x, top)
      ..lineTo(x, bottom)
      ..moveTo(x, mid)
      ..lineTo(x + hw, mid)
      ..moveTo(x + hw, top)
      ..lineTo(x + hw, bottom);
    x += _h * h + g;

    // O：从顶端起笔画满一圈。
    final center = Offset(x - s / 2 + h / 2, mid);
    final letterO = Path()
      ..addArc(
        Rect.fromCircle(center: center, radius: r),
        -math.pi / 2,
        2 * math.pi,
      );

    for (final (i, letter) in [letterE, letterC, letterH, letterO].indexed) {
      final t = Curves.easeInOutCubic.transform(
        ((trace - i * _letterStep) / _letterSpan).clamp(0.0, 1.0),
      );
      if (t == 0) continue;
      if (t == 1) {
        final p = press?[i] ?? 0;
        if (p != 0) {
          // 被按住的字母下沉并略微缩小，松手时带着回弹越过原位一点。
          canvas
            ..save()
            ..translate(centers[i], mid + p * h * _sink)
            ..scale(1 - p * _shrink)
            ..translate(-centers[i], -mid);
        }
        // 画完后 O 用闭合的圆，避免起笔处两个圆头叠出接缝。
        i == 3
            ? canvas.drawCircle(center, r, ink)
            : canvas.drawPath(letter, ink);
        if (p != 0) canvas.restore();
        continue;
      }
      final metrics = letter.computeMetrics().toList();
      var left =
          t * metrics.fold<double>(0, (sum, PathMetric m) => sum + m.length);
      for (final m in metrics) {
        if (left <= 0) break;
        canvas.drawPath(m.extractPath(0, math.min(left, m.length)), ink);
        left -= m.length;
      }
    }

    // 回声：松开的字母留下一个向外放大、渐渐淡去的细线轮廓。
    // 先画进一层再整体淡出，笔画交叠处才不会更深。
    for (final (i, t) in touch?.echoes ?? const <(int, double)>[]) {
      final k = 1 + .42 * Curves.easeOutCubic.transform(t);
      final bounds = Rect.fromCenter(
        center: Offset(centers[i], mid),
        width: (_widths[i] * h + s) * k,
        height: (h + s) * k,
      );
      canvas
        ..saveLayer(
          bounds,
          Paint()..color = Color.fromRGBO(0, 0, 0, .42 * (1 - t) * (1 - t)),
        )
        ..translate(centers[i], mid)
        ..scale(k)
        ..translate(-centers[i], -mid);
      final ghost = Paint()
        ..color = color.withValues(alpha: 1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * (.55 - .25 * t) / k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      i == 3
          ? canvas.drawCircle(center, r, ghost)
          : canvas.drawPath([letterE, letterC, letterH][i], ghost);
      canvas.restore();
    }

    // 声波跟着 O 一起下沉，按住 O 时向里收一点。
    final pressO = press?[3] ?? 0;
    final waveCenter = center.translate(0, pressO * h * _sink);
    final ripple = touch?.ripple ?? 1;
    for (final (i, grow) in _waves.indexed) {
      // 两道波错开出发，从 O 的边缘向外扩到位，同时淡入。
      final start = .25 + i * .18;
      final t = Curves.easeOutCubic.transform(
        ((reveal - start) / .5).clamp(0.0, 1.0),
      );
      if (t == 0) continue;
      // 起伏：亮点在一个循环的前半段从内圈走到外圈，循环首尾都回到常态。
      // 松手拨动的那一下走得更快，两者取亮的一个。
      final lit = math.max(
        1 - ((pulse - .2 - i * .2).abs() / .2).clamp(0.0, 1.0),
        1 - ((ripple - .25 - i * .25).abs() / .25).clamp(0.0, 1.0),
      );
      final base = i == 0 ? .5 : .22;
      final alpha =
          base + ((i == 0 ? .95 : .6) - base) * Curves.easeInOut.transform(lit);
      final sweep = (i == 0 ? 56 : 44) * math.pi / 180;
      canvas.drawArc(
        Rect.fromCircle(
          center: waveCenter,
          radius: r * (1 + grow * t * (1 - pressO * .22)),
        ),
        -sweep / 2,
        sweep,
        false,
        Paint()
          ..color = waveColor.withValues(alpha: waveColor.a * alpha * t)
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * (i == 0 ? .8 : .65)
          ..strokeCap = StrokeCap.round,
      );
    }

    // 拨动后多出一道波继续往外走，越远越淡。
    if (ripple > .35 && ripple < 1 && reveal == 1) {
      final t = (ripple - .35) / .65;
      const sweep = 36 * math.pi / 180;
      canvas.drawArc(
        Rect.fromCircle(
          center: waveCenter,
          radius:
              r * (1 + _waves.last + .78 * Curves.easeOutCubic.transform(t)),
        ),
        -sweep / 2,
        sweep,
        false,
        Paint()
          ..color = waveColor.withValues(
            alpha: waveColor.a * .3 * (1 - t) * math.min(1, t * 5),
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * .55
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) =>
      old.color != color ||
      old.waveColor != waveColor ||
      old.height != height ||
      old.reveal != reveal ||
      old.trace != trace ||
      old.pulse != pulse ||
      old.touch != touch;
}

/// 字标此刻被手指按出的形态。持有者改完数值后调用 [changed]，字标随之重画。
class WordmarkTouch extends ChangeNotifier {
  /// 四个字母各自被按下的程度：0 在原位，1 按到底，回弹途中会略小于 0。
  final press = List<double>.filled(4, 0);

  /// 正在散开的回声：字母序号与进度（0–1）。
  final echoes = <(int, double)>[];

  /// 声波被拨动后的进度（0–1），1 表示已经平静。
  double ripple = 1;

  void changed() => notifyListeners();
}
