import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart' show PlaybackParametricBand;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../settings/equalizer_presets.dart';
import '../settings/filter_response.dart';
import '../settings/parametric_equalizer.dart';

const _padX = 22.0;
const _top = 16.0;
const _labels = 34.0;

/// 手指离圆点多近算按到它。
const _reach = 28.0;

/// 叠加后可能超过 ±12 dB，图上多留一点余量再截断。
const _span = 15.0;

final _grid = logFrequencies(128);
const _ticks = <double>[50, 100, 200, 500, 1000, 2000, 5000, 10000];

double _fraction(double hz) =>
    (math.log(hz / 20) / math.log(1000)).clamp(0.0, 1.0);

double _hzAt(double f) => 20 * math.pow(1000, f.clamp(0.0, 1.0)).toDouble();

/// 三位有效数字，例如 1234 → 1230、87.6 → 87.6。
double _niceHz(double hz) {
  final mag = math.pow(10, (math.log(hz) / math.ln10).floor() - 2).toDouble();
  return (hz / mag).round() * mag;
}

/// 参数均衡的实际频响：各滤波器叠加的曲线，每个滤波器一个可拖的圆点。
///
/// 按住圆点拖动同时改频率（横）和增益（纵）；轻点圆点选中，轻点空白处在
/// 那里加一个滤波器。只有按在圆点上才拿走手势，其余地方照常滚动页面。
class PeqGraph extends StatefulWidget {
  const PeqGraph({
    super.key,
    required this.bands,
    required this.selected,
    required this.enabled,
    required this.onSelect,
    required this.onChanged,
    required this.onAdd,
    required this.onDrag,
    this.flat = false,
    this.onDisabledTouch,
    this.haptics = true,
    this.height = 280,
  });

  final List<PlaybackParametricBand> bands;
  final int? selected;
  final bool enabled, haptics;

  /// 按住对比时曲线压平，圆点留在原处。
  final bool flat;
  final ValueChanged<int> onSelect;
  final void Function(int index, PlaybackParametricBand band) onChanged;
  final ValueChanged<PlaybackParametricBand> onAdd;

  /// 正在拖的滤波器；松手为 null。
  final ValueChanged<int?> onDrag;

  /// 关闭时轻点图：页面借此直接打开均衡器。
  final VoidCallback? onDisabledTouch;
  final double height;

  @override
  State<PeqGraph> createState() => _PeqGraphState();
}

class _PeqGraphState extends State<PeqGraph>
    with SingleTickerProviderStateMixin {
  late final _motion = _PeqMotion(this);
  Size _size = Size.zero;
  int? _drag;
  Offset _grab = Offset.zero;

  @override
  void initState() {
    super.initState();
    _retarget();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.reduced = Motion.reduced(context);
  }

  @override
  void didUpdateWidget(PeqGraph old) {
    super.didUpdateWidget(old);
    if (old.flat != widget.flat || !listEquals(old.bands, widget.bands)) {
      _retarget();
    }
  }

  void _retarget() => _motion.setTarget(
    widget.flat || widget.bands.isEmpty
        ? List<double>.filled(_grid.length, 0)
        : peqResponse(widget.bands, _grid),
  );

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Rect get _plot =>
      Rect.fromLTRB(_padX, _top, _size.width - _padX, _size.height - _labels);

  Offset _node(PlaybackParametricBand b) =>
      _toPoint(_plot, b.frequencyHz, b.gainDb);

  /// 离 [p] 最近、在可按范围内的圆点；选中的那个重叠时优先。
  int? _nodeAt(Offset p) {
    int? best;
    var bestD = _reach;
    for (final (i, b) in widget.bands.indexed) {
      var d = (_node(b) - p).distance;
      if (i == widget.selected) d -= 6;
      if (d < bestD) {
        best = i;
        bestD = d;
      }
    }
    return best;
  }

  void _haptic(void Function(BuildContext) f) {
    if (widget.haptics) f(context);
  }

  void _panStart(DragStartDetails d) {
    final i = _nodeAt(d.localPosition);
    if (i == null) return;
    _drag = i;
    _grab = _node(widget.bands[i]) - d.localPosition;
    _motion
      ..fast = true
      ..setDragging(true);
    widget.onSelect(i);
    widget.onDrag(i);
    _haptic(EchoHaptics.selectionClick);
  }

  void _panUpdate(DragUpdateDetails d) {
    final i = _drag;
    if (i == null || i >= widget.bands.length) return;
    final old = widget.bands[i];
    final p = d.localPosition + _grab;
    final plot = _plot;
    final hz = _niceHz(_hzAt((p.dx - plot.left) / plot.width));
    var gain = _gainAt(plot, p.dy);
    if (gain.abs() < .3) gain = 0;
    final next = peqNormalize((
      type: old.type,
      frequencyHz: hz,
      gainDb: gain,
      q: old.q,
    ));
    if (next == old) return;
    if (next.gainDb == 0 && old.gainDb != 0) {
      _haptic(EchoHaptics.lightImpact);
    } else if (next.gainDb.abs() == eqMaxGain &&
        old.gainDb.abs() != eqMaxGain) {
      _haptic(EchoHaptics.mediumImpact);
    } else if (next.gainDb.truncate() != old.gainDb.truncate()) {
      _haptic(EchoHaptics.selectionClick);
    }
    widget.onChanged(i, next);
  }

  void _panEnd() {
    if (_drag == null) return;
    _drag = null;
    _motion
      ..fast = false
      ..setDragging(false);
    widget.onDrag(null);
  }

  void _tap(TapUpDetails d) {
    if (!widget.enabled) {
      widget.onDisabledTouch?.call();
      return;
    }
    final p = d.localPosition;
    if (_nodeAt(p) case final i?) {
      _haptic(EchoHaptics.selectionClick);
      widget.onSelect(i);
      return;
    }
    final plot = _plot;
    if (widget.bands.length >= peqMaxFilters || !plot.inflate(8).contains(p)) {
      return;
    }
    final hz = _niceHz(_hzAt((p.dx - plot.left) / plot.width));
    var gain = _gainAt(plot, p.dy);
    if (gain.abs() < .5) gain = 0;
    // 两端默认用搁架，中间用峰值。
    final type = hz <= 60
        ? 'LS'
        : hz >= 10000
        ? 'HS'
        : 'PK';
    _haptic(EchoHaptics.lightImpact);
    widget.onAdd(
      peqNormalize((
        type: type,
        frequencyHz: hz,
        gainDb: gain,
        q: type == 'PK' ? 1.0 : .71,
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        _size = Size(box.maxWidth, widget.height);
        return SizedBox(
          width: box.maxWidth,
          height: widget.height,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              _NodePan: GestureRecognizerFactoryWithHandlers<_NodePan>(
                _NodePan.new,
                (r) => r
                  ..allows = ((p) => widget.enabled && _nodeAt(p) != null)
                  // 比页面滚动的触发距离更短，按在圆点上时图先拿到手势。
                  ..gestureSettings = const DeviceGestureSettings(touchSlop: 4)
                  ..onStart = _panStart
                  ..onUpdate = _panUpdate
                  ..onEnd = ((_) => _panEnd())
                  ..onCancel = _panEnd,
              ),
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (r) => r.onTapUp = _tap,
                  ),
            },
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _PeqPainter(
                  motion: _motion,
                  bands: widget.bands,
                  selected: widget.selected,
                  colors: c,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

Offset _toPoint(Rect plot, double hz, double gain) =>
    Offset(plot.left + _fraction(hz) * plot.width, _y(plot, gain));

double _y(Rect plot, double g) =>
    plot.top +
    (1 - (g.clamp(-_span, _span) + eqMaxGain) / (eqMaxGain * 2)) * plot.height;

double _gainAt(Rect plot, double y) =>
    (eqMaxGain - (y - plot.top) / plot.height * eqMaxGain * 2).clamp(
      -eqMaxGain,
      eqMaxGain,
    );

/// 只接受按在圆点上的拖动；其余按下交给外层滚动。
class _NodePan extends PanGestureRecognizer {
  bool Function(Offset local)? allows;

  @override
  bool isPointerAllowed(PointerEvent event) =>
      (allows?.call(event.localPosition) ?? false) &&
      super.isPointerAllowed(event);
}

/// 频响曲线追目标的动画，以及拖动指示的出现程度。空闲时停表。
class _PeqMotion extends ChangeNotifier {
  _PeqMotion(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  Duration _last = Duration.zero;

  /// 从平线起步，进页时曲线升起。
  final shown = List<double>.filled(_grid.length, 0);
  List<double> _target = List<double>.filled(_grid.length, 0);

  double drag = 0;
  double _dragV = 0;
  bool _dragOn = false;

  /// 拖动时曲线几乎跟手；其余变化（加减滤波器、换类型）带一点过渡。
  bool fast = false;
  bool reduced = false;

  void setTarget(List<double> target) {
    _target = target;
    _kick();
  }

  void setDragging(bool on) {
    if (_dragOn == on) return;
    _dragOn = on;
    _kick();
  }

  void _kick() {
    if (reduced) {
      shown.setAll(0, _target);
      drag = _dragOn ? 1 : 0;
      _dragV = 0;
      notifyListeners();
      return;
    }
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : math.min(.032, (now - _last).inMicroseconds / 1e6);
    _last = now;
    var busy = false;

    final k = 1 - math.exp(-(fast ? 48 : 16) * dt);
    for (var i = 0; i < shown.length; i++) {
      final d = _target[i] - shown[i];
      if (d.abs() > .004) {
        shown[i] += d * k;
        busy = true;
      } else {
        shown[i] = _target[i];
      }
    }

    final t = _dragOn ? 1.0 : 0.0;
    _dragV += (-420 * (drag - t) - 26 * _dragV) * dt;
    drag += _dragV * dt;
    if ((drag - t).abs() > .002 || _dragV.abs() > .01) {
      busy = true;
    } else {
      drag = t;
      _dragV = 0;
    }

    notifyListeners();
    if (!busy) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

class _PeqPainter extends CustomPainter {
  _PeqPainter({
    required this.motion,
    required this.bands,
    required this.selected,
    required this.colors,
  }) : super(repaint: motion);

  final _PeqMotion motion;
  final List<PlaybackParametricBand> bands;
  final int? selected;
  final EchoColors colors;

  static final _labelCache = <(String, Color, bool), TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors;
    final plot = Rect.fromLTRB(
      _padX,
      _top,
      size.width - _padX,
      size.height - _labels,
    );
    double x(double hz) => plot.left + _fraction(hz) * plot.width;
    final zero = _y(plot, 0);

    final line = Paint()
      ..color = c.line
      ..strokeWidth = 1;
    for (final hz in _ticks) {
      canvas.drawLine(
        Offset(x(hz), plot.top + 20),
        Offset(x(hz), plot.bottom - 8),
        line,
      );
    }
    canvas.drawLine(
      Offset(plot.left, zero),
      Offset(plot.right, zero),
      Paint()
        ..color = c.fg.withValues(alpha: .12)
        ..strokeWidth = 1,
    );

    final curve = _path(motion.shown, plot);
    final area = Path.from(curve)
      ..lineTo(plot.right, zero)
      ..lineTo(plot.left, zero)
      ..close();
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, size.width, zero))
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.fg.withValues(alpha: .2), c.fg.withValues(alpha: 0)],
          ).createShader(Rect.fromLTRB(0, _y(plot, eqMaxGain), 0, zero)),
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
            colors: [c.fg.withValues(alpha: 0), c.fg.withValues(alpha: .13)],
          ).createShader(Rect.fromLTRB(0, zero, 0, _y(plot, -eqMaxGain))),
      )
      ..restore();

    // 选中的那一段单独描一道淡线，看得出它自己管多宽。
    final sel = selected;
    if (sel != null && sel < bands.length) {
      final own = _path(peqResponse([bands[sel]], _grid), plot);
      canvas.drawPath(
        Path.from(own)
          ..lineTo(plot.right, zero)
          ..lineTo(plot.left, zero)
          ..close(),
        Paint()..color = c.fg.withValues(alpha: .06),
      );
      canvas.drawPath(
        own,
        Paint()
          ..color = c.fg.withValues(alpha: .28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    canvas.drawPath(
      curve,
      Paint()
        ..color = c.fg
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );

    // 圆点：未选中是空心小环，选中是实心点，拖动时带一圈光晕和读数气泡。
    final d = motion.drag;
    for (final (i, b) in bands.indexed) {
      if (i == sel) continue;
      final p = _toPoint(plot, b.frequencyHz, b.gainDb);
      canvas
        ..drawCircle(p, 5.5, Paint()..color = c.bg)
        ..drawCircle(
          p,
          5.5,
          Paint()
            ..color = c.fg2
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
    }
    if (sel != null && sel < bands.length) {
      final b = bands[sel];
      final p = _toPoint(plot, b.frequencyHz, b.gainDb);
      final o = d.clamp(0.0, 1.0);
      if (d > .01) {
        canvas
          ..drawRect(
            Rect.fromLTWH(p.dx - .5, plot.top, 1, plot.height),
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  c.fg.withValues(alpha: 0),
                  c.fg.withValues(alpha: .35 * o),
                  c.fg.withValues(alpha: 0),
                ],
              ).createShader(Rect.fromLTWH(0, plot.top, 1, plot.height)),
          )
          ..drawCircle(
            p,
            17 * d,
            Paint()..color = c.fg.withValues(alpha: .08 * o),
          );
      }
      canvas
        ..drawCircle(p, 7 + 1.5 * d, Paint()..color = c.fg)
        ..drawCircle(p, 2.5, Paint()..color = c.bg);
      if (d > .01) _bubble(canvas, size, p, b, d);
    }

    for (final hz in _ticks) {
      final tp = _label(hz >= 1000 ? '${hz ~/ 1000}k' : '${hz.round()}', c.fg3);
      tp.paint(
        canvas,
        Offset(x(hz) - tp.width / 2, size.height - 10 - tp.height),
      );
    }
  }

  Path _path(List<double> gains, Rect plot) {
    final path = Path();
    for (var i = 0; i < gains.length; i++) {
      final p = Offset(
        plot.left + i / (gains.length - 1) * plot.width,
        _y(plot, gains[i]),
      );
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path;
  }

  /// 圆点上方的「1.23 kHz · +3.5」，靠顶时翻到下方；随拖动弹出。
  void _bubble(
    Canvas canvas,
    Size size,
    Offset dot,
    PlaybackParametricBand b,
    double a,
  ) {
    final tp = _label(
      '${formatHz(b.frequencyHz)} · ${formatGainNumber(b.gainDb)}',
      colors.bg,
      bold: true,
    );
    final w = tp.width + 16, h = tp.height + 8;
    final above = dot.dy - 24 - h > 0;
    final cy = above ? dot.dy - 24 - h / 2 : dot.dy + 24 + h / 2;
    final cx = dot.dx.clamp(w / 2 + 4, size.width - w / 2 - 4);
    final s = a.clamp(0.0, 1.2);
    canvas
      ..save()
      ..translate(dot.dx, dot.dy)
      ..scale(s)
      ..translate(-dot.dx, -dot.dy)
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy), width: w, height: h),
          Radius.circular(h / 2),
        ),
        Paint()..color = colors.fg,
      );
    tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
    canvas.restore();
  }

  static TextPainter _label(String text, Color color, {bool bold = false}) =>
      _labelCache[(text, color, bold)] ??= () {
        if (_labelCache.length > 400) _labelCache.clear();
        return TextPainter(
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
      }();

  @override
  bool shouldRepaint(_PeqPainter old) =>
      old.motion != motion ||
      old.bands != bands ||
      old.selected != selected ||
      old.colors != colors;
}
