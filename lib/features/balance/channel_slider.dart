import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';

/// 细轨滑块：从 [origin] 往两侧填充，手柄是一根竖条，按住时变高。
///
/// 靠近 [origin] 不足 [snap] 时吸附过去，经过 [origin] 时轻触感。
class ChannelSlider extends StatefulWidget {
  const ChannelSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
    required this.label,
    required this.valueText,
    this.origin = 0,
    this.snap = 0,
    this.ticks = 0,
    this.height = 30,
    this.handle = 16,
    this.color,
    this.haptics = true,
  });

  final double value, min, max, step, origin, snap;
  final ValueChanged<double> onChanged;
  final String label;
  final String Function(double) valueText;

  /// 均分刻度数，0 表示不画；落在 [origin] 上的刻度更长。
  final int ticks;
  final double height, handle;
  final Color? color;
  final bool haptics;

  @override
  State<ChannelSlider> createState() => _ChannelSliderState();
}

class _ChannelSliderState extends State<ChannelSlider> {
  static const _pad = 4.0;
  bool _held = false;

  double _quantize(double v) {
    final w = widget;
    var q = (v / w.step).round() * w.step;
    q = q.clamp(w.min, w.max).toDouble();
    if (w.snap > 0 && (q - w.origin).abs() < w.snap) q = w.origin;
    // 消掉浮点尾数，例如 0.30000000000000004。
    return double.parse(q.toStringAsFixed(4));
  }

  void _emit(double v) {
    final q = _quantize(v);
    if (q == widget.value) return;
    if (widget.haptics && q == widget.origin) EchoHaptics.selectionClick(context);
    widget.onChanged(q);
  }

  void _at(double dx, double width) {
    final w = widget;
    final t = ((dx - _pad) / (width - _pad * 2)).clamp(0.0, 1.0);
    _emit(w.min + t * (w.max - w.min));
  }

  void _hold(bool v) {
    if (_held != v) setState(() => _held = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final w = widget;
    final accent = w.color ?? c.fg;
    return Semantics(
      slider: true,
      label: w.label,
      value: w.valueText(w.value),
      increasedValue: w.valueText(_quantize(w.value + w.step)),
      decreasedValue: w.valueText(_quantize(w.value - w.step)),
      onIncrease: () => _emit(w.value + w.step),
      onDecrease: () => _emit(w.value - w.step),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              _hold(true);
              _at(d.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (d) => _at(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) => _hold(false),
            onHorizontalDragCancel: () => _hold(false),
            onTapDown: (_) => _hold(true),
            onTapUp: (d) {
              _hold(false);
              _at(d.localPosition.dx, width);
            },
            onTapCancel: () => _hold(false),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _held ? w.handle + 8 : w.handle),
              duration: Motion.of(context, Motion.fast),
              curve: Motion.springOf(context),
              builder: (context, handle, _) => CustomPaint(
                size: Size(width, w.height),
                painter: _TrackPainter(
                  t: (w.value - w.min) / (w.max - w.min),
                  origin: (w.origin - w.min) / (w.max - w.min),
                  ticks: w.ticks,
                  handle: handle,
                  pad: _pad,
                  track: c.fg.withValues(alpha: c.isDark ? .14 : .12),
                  tick: c.fg.withValues(alpha: c.isDark ? .16 : .14),
                  mid: c.fg3,
                  fill: accent,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  _TrackPainter({
    required this.t,
    required this.origin,
    required this.ticks,
    required this.handle,
    required this.pad,
    required this.track,
    required this.tick,
    required this.mid,
    required this.fill,
  });

  final double t, origin, handle, pad;
  final int ticks;
  final Color track, tick, mid, fill;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final span = size.width - pad * 2;
    double x(double f) => pad + f * span;
    final line = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(Offset(x(0), y), Offset(x(1), y), line..color = track);

    if (ticks > 0) {
      final p = Paint()..strokeWidth = 1;
      for (var i = 0; i <= ticks; i++) {
        // 落在原点上的那根刻度加长，量程不对称时也指向 0。
        final center = (i / ticks - origin).abs() < 1e-6;
        final h = center ? 7.0 : 3.0;
        final dx = x(i / ticks);
        canvas.drawLine(
          Offset(dx, y - h),
          Offset(dx, y + h),
          p..color = center ? mid : tick,
        );
      }
    }

    final hx = x(t.clamp(0, 1));
    final ox = x(origin);
    if ((hx - ox).abs() > .5) {
      canvas.drawLine(Offset(ox, y), Offset(hx, y), line..color = fill);
    }

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(hx, y), width: 4, height: handle),
        const Radius.circular(2),
      ),
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.t != t ||
      old.handle != handle ||
      old.fill != fill ||
      old.track != track ||
      old.ticks != ticks;
}
