import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';
import 'eq_curve.dart';
import 'eq_motion.dart';

const _padX = 22.0;
const _top = 16.0;
const _labels = 34.0;
const _step = .5;

/// 均衡器主图：整块区域都能按。按住后上下拖动调离手指最近的一段，
/// 横向滑过去换到相邻频段，双击把该段归零。横向起手则只扫看各段数值。
///
/// 拖动是相对的：按下时数值不跳，跟着手指位移变化；经过 0 dB 有一点吸附。
/// 用纵向拖动识别：它和外层列表的滚动同样灵敏，按在图上时图先拿到手势。
class EqGraph extends StatefulWidget {
  const EqGraph({
    super.key,
    required this.motion,
    required this.gains,
    required this.enabled,
    required this.onBand,
    required this.onActive,
    this.onDisabledTouch,
    this.haptics = true,
    this.height = 280,
  });

  /// 关闭时轻点图：页面借此直接打开均衡器。
  final VoidCallback? onDisabledTouch;

  final EqCurveMotion motion;
  final List<double> gains;
  final bool enabled;
  final void Function(int band, double gain) onBand;
  final ValueChanged<int?> onActive;
  final bool haptics;
  final double height;

  @override
  State<EqGraph> createState() => _EqGraphState();
}

class _EqGraphState extends State<EqGraph> {
  int? _band;
  double _y0 = 0, _g0 = 0;
  double _width = 0;

  /// 两个方向的识别器都在等：都放弃且没人接手时才算松手。
  int _pending = 0;
  Axis? _axis;

  double get _plotH => widget.height - _top - _labels;

  /// 每 dB 对应的像素；稍放大行程让手感更稳。
  double get _perDb => _plotH / (eqMaxGain * 2) * 1.2;

  int _bandAt(double x) =>
      eqBandNear(((x - _padX) / (_width - _padX * 2)).clamp(0.0, 1.0));

  void _haptic(void Function(BuildContext) f) {
    if (widget.haptics) f(context);
  }

  void _down(Offset p) {
    _pending++;
    if (_band != null) return;
    if (!widget.enabled) return;
    final i = _bandAt(p.dx);
    _axis = null;
    _anchor(i, p.dy);
    widget.motion.setActive(i);
    widget.onActive(i);
  }

  void _anchor(int band, double y) {
    _band = band;
    _y0 = y;
    _g0 = widget.gains[band];
  }

  void _start(Axis axis) => _axis ??= axis;

  void _move(Offset p) {
    final band = _band;
    if (band == null) return;
    final i = _bandAt(p.dx);
    if (i != band) {
      _anchor(i, p.dy);
      widget.motion.setActive(i);
      widget.onActive(i);
      _haptic(EchoHaptics.selectionClick);
      return;
    }
    // 横向起手只是扫看各段数值，不改增益。
    if (_axis != Axis.vertical) return;
    final raw = _g0 + (_y0 - p.dy) / _perDb;
    // 超出范围时像橡皮筋一样多拉出一点，阻力越来越大。
    final over = raw.abs() - eqMaxGain;
    widget.motion.stretch(
      over > 0 ? raw.sign * 1.6 * (1 - 1 / (1 + over / 4)) : 0,
    );
    var g = raw.abs() < .6 ? 0.0 : raw;
    g = ((g / _step).round() * _step).clamp(-eqMaxGain, eqMaxGain);
    final old = widget.gains[i];
    if (g == old) return;
    widget.motion.captureGhost();
    if (g == 0) {
      widget.motion.pulseZero();
      _haptic(EchoHaptics.lightImpact);
    } else if (g.abs() == eqMaxGain) {
      _haptic(EchoHaptics.mediumImpact);
    } else if (g.truncate() != old.truncate() || g.sign != old.sign) {
      // 每过一个整 dB 轻轻一格，像有刻度的旋钮。
      _haptic(EchoHaptics.selectionClick);
    }
    widget.onBand(i, g);
  }

  void _end() {
    _pending = 0;
    _release();
  }

  void _cancel() {
    _pending = (_pending - 1).clamp(0, 2);
    if (_pending == 0 && _axis == null) _release();
  }

  void _release() {
    _axis = null;
    if (_band == null) return;
    _band = null;
    widget.motion.setActive(null);
    widget.onActive(null);
  }

  void _zero(Offset p) {
    if (!widget.enabled) return;
    final i = _bandAt(p.dx);
    if (widget.gains[i] == 0) return;
    widget.motion
      ..captureGhost()
      ..pulseZero();
    _haptic(EchoHaptics.lightImpact);
    widget.onBand(i, 0);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        _width = box.maxWidth;
        return SizedBox(
          height: widget.height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragDown: (d) => _down(d.localPosition),
            onVerticalDragStart: (_) => _start(Axis.vertical),
            onVerticalDragUpdate: (d) => _move(d.localPosition),
            onVerticalDragEnd: (_) => _end(),
            onVerticalDragCancel: _cancel,
            onHorizontalDragDown: (d) => _down(d.localPosition),
            onHorizontalDragStart: (_) => _start(Axis.horizontal),
            onHorizontalDragUpdate: (d) => _move(d.localPosition),
            onHorizontalDragEnd: (_) => _end(),
            onHorizontalDragCancel: _cancel,
            onDoubleTapDown: (d) => _zero(d.localPosition),
            onDoubleTap: () {},
            onTap: widget.enabled ? null : widget.onDisabledTouch,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _EqGraphPainter(widget.motion, c),
                  ),
                ),
                _BandSemantics(
                  gains: widget.gains,
                  enabled: widget.enabled,
                  onSet: widget.onBand,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 给读屏用的十个可调节点：上滑或音量键逐 0.5 dB 调整。
class _BandSemantics extends StatelessWidget {
  const _BandSemantics({
    required this.gains,
    required this.enabled,
    required this.onSet,
  });
  final List<double> gains;
  final bool enabled;
  final void Function(int band, double gain) onSet;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(_padX, _top, _padX, _labels),
    child: Row(
      children: [
        for (final (i, hz) in eqBands.indexed)
          Expanded(
            child: Builder(
              builder: (context) {
                final g = gains[i];
                final up = (g + _step).clamp(-eqMaxGain, eqMaxGain);
                final down = (g - _step).clamp(-eqMaxGain, eqMaxGain);
                return Semantics(
                  container: true,
                  slider: true,
                  enabled: enabled,
                  label: context.l10n.frequencyHertz(hz),
                  value: formatGain(g),
                  increasedValue: formatGain(up),
                  decreasedValue: formatGain(down),
                  onIncrease: enabled ? () => onSet(i, up) : null,
                  onDecrease: enabled ? () => onSet(i, down) : null,
                  child: const SizedBox.expand(),
                );
              },
            ),
          ),
      ],
    ),
  );
}

class _EqGraphPainter extends CustomPainter {
  _EqGraphPainter(this.m, this.c) : super(repaint: m);
  final EqCurveMotion m;
  final EchoColors c;

  static final _labelCache = <(String, Color, bool), TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    final left = _padX, right = size.width - _padX;
    final plotH = size.height - _top - _labels;
    double y(double g) =>
        _top +
        (1 -
                (g.clamp(-eqMaxGain - 1.5, eqMaxGain + 1.5) + eqMaxGain) /
                    (eqMaxGain * 2)) *
            plotH;
    double x(double f) => left + f * (right - left);
    final zero = y(0);
    final ink = Color.lerp(c.fg3, c.fg, m.lit)!;

    // 频段淡竖线
    final line = Paint()
      ..color = c.line
      ..strokeWidth = 1;
    for (var i = 0; i < eqBands.length; i++) {
      final bx = x(eqBandFraction(i));
      canvas.drawLine(
        Offset(bx, _top + 20),
        Offset(bx, _top + plotH - 8),
        line,
      );
    }
    // 0 dB 线，吸附时闪一下
    canvas.drawLine(
      Offset(left, zero),
      Offset(right, zero),
      Paint()
        ..color = c.fg.withValues(alpha: .12 + m.flash * .5)
        ..strokeWidth = 1 + m.flash,
    );

    final rect = Rect.fromLTRB(left, _top, right, _top + plotH);
    final curve = eqCurvePath(m.shown, rect, y);
    final area = Path.from(curve)
      ..lineTo(right, zero)
      ..lineTo(left, zero)
      ..close();
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, zero));
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ink.withValues(alpha: .16 * m.lit + .04),
            ink.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTRB(0, y(eqMaxGain), 0, zero)),
    );
    canvas
      ..restore()
      ..save()
      ..clipRect(Rect.fromLTRB(0, zero, size.width, size.height));
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ink.withValues(alpha: 0),
            ink.withValues(alpha: .1 * m.lit + .03),
          ],
        ).createShader(Rect.fromLTRB(0, zero, 0, y(-eqMaxGain))),
    );
    canvas.restore();
    // 拖动前的曲线留一道淡影作对照，随指示一起淡出。
    if (m.ghost case final ghost? when m.indicator > .01) {
      canvas.drawPath(
        eqCurvePath(ghost, rect, y),
        Paint()
          ..color = c.fg.withValues(alpha: .22 * m.indicator.clamp(0.0, 1.0))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
    canvas.drawPath(
      curve,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );

    // 拖动指示：上下渐隐的细竖线 + 圆点，弹簧出现
    final a = m.indicator;
    if (a > .01) {
      final ix = x(m.indicatorX);
      final cy = _curveYAt(m.indicatorX, rect, y);
      final o = a.clamp(0.0, 1.0);
      canvas.drawRect(
        Rect.fromLTWH(ix - .5, _top, 1, plotH),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.fg.withValues(alpha: 0),
              c.fg.withValues(alpha: .35 * o),
              c.fg.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromLTWH(0, _top, 1, plotH)),
      );
      canvas
        ..drawCircle(
          Offset(ix, cy),
          16 * a,
          Paint()..color = c.fg.withValues(alpha: .08 * o),
        )
        ..drawCircle(Offset(ix, cy), 7 * a, Paint()..color = c.fg)
        ..drawCircle(Offset(ix, cy), 2.5 * o, Paint()..color = c.bg);
      if (m.activeGain case final g?) {
        _bubble(canvas, size, Offset(ix, cy), g, a);
      }
    }

    // 频率刻度
    for (var i = 0; i < eqBands.length; i++) {
      final on = i == m.active;
      final tp = _label(eqBandLabel(eqBands[i]), on ? c.fg : c.fg3, on);
      tp.paint(
        canvas,
        Offset(
          x(eqBandFraction(i)) - tp.width / 2,
          size.height - 10 - tp.height,
        ),
      );
    }
  }

  /// 手指旁的数值气泡：在圆点上方，靠顶时翻到下方；随指示弹出。
  void _bubble(Canvas canvas, Size size, Offset dot, double gain, double a) {
    final tp = _label(formatGain(gain), c.bg, true);
    final w = tp.width + 16, h = tp.height + 8;
    final above = dot.dy - 22 - h > 0;
    final cy = above ? dot.dy - 22 - h / 2 : dot.dy + 22 + h / 2;
    final cx = dot.dx.clamp(w / 2 + 4, size.width - w / 2 - 4);
    final s = a.clamp(0.0, 1.2);
    canvas
      ..save()
      ..translate(dot.dx, dot.dy)
      ..scale(s)
      ..translate(-dot.dx, -dot.dy);
    final r = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy), width: w, height: h),
      Radius.circular(h / 2),
    );
    canvas.drawRRect(r, Paint()..color = c.fg);
    tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
    canvas.restore();
  }

  /// 指示点落在曲线上：在相邻两段之间按横向位置插值。
  double _curveYAt(double f, Rect rect, double Function(double) y) {
    final n = eqBands.length;
    if (f <= eqBandFraction(0)) return y(m.shown.first);
    if (f >= eqBandFraction(n - 1)) return y(m.shown.last);
    for (var i = 0; i < n - 1; i++) {
      final a = eqBandFraction(i), b = eqBandFraction(i + 1);
      if (f <= b) {
        final t = (f - a) / (b - a);
        final s = t * t * (3 - 2 * t);
        return y(m.shown[i] + (m.shown[i + 1] - m.shown[i]) * s);
      }
    }
    return y(m.shown.last);
  }

  static TextPainter _label(String text, Color color, bool bold) =>
      _labelCache[(text, color, bold)] ??= TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: 11,
            height: 14 / 11,
            color: color,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  bool shouldRepaint(_EqGraphPainter old) => old.m != m || old.c != c;
}
