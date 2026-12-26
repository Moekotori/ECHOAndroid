import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import 'plugin_widgets.dart';

/// 插件的数值参数：一排刻度从左亮到当前值，竖针标出位置。
/// 数值按范围取整（跨度 10 以上取整数，否则保留一到两位小数）。
class PluginSlider extends StatefulWidget {
  const PluginSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  State<PluginSlider> createState() => _PluginSliderState();
}

class _PluginSliderState extends State<PluginSlider> {
  bool _dragging = false;

  double get _range => widget.max - widget.min;
  int get _digits => _range >= 10
      ? 0
      : _range >= 1
      ? 1
      : 2;

  String _format(double v) => v.toStringAsFixed(_digits);

  double _snap(double v) =>
      double.parse(_format(v.clamp(widget.min, widget.max)));

  void _write(double v) {
    final next = _snap(v);
    if (next == widget.value) return;
    if (next == widget.min || next == widget.max) {
      EchoHaptics.selectionClick(context);
    }
    widget.onChanged(next);
  }

  void _setAt(double dx, double width) {
    final usable = width - _TickPainter.inset * 2;
    final t = ((dx - _TickPainter.inset) / usable).clamp(0.0, 1.0);
    _write(widget.min + t * _range);
  }

  void _drag(bool on) => setState(() => _dragging = on);

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final accent = pluginAccent(context);
    final v = widget.value.clamp(widget.min, widget.max);
    final nudge = _range / 20;
    final inset = PluginRowInset.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 14, inset, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
                ),
              ),
              Text(
                _format(v),
                style: TextStyle(
                  fontSize: 16,
                  height: 22 / 16,
                  color: c.fg2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(
            slider: true,
            label: widget.label,
            value: _format(v),
            increasedValue: _format(_snap(v + nudge)),
            decreasedValue: _format(_snap(v - nudge)),
            onIncrease: () => _write(v + nudge),
            onDecrease: () => _write(v - nudge),
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) {
                    _drag(true);
                    _setAt(d.localPosition.dx, w);
                  },
                  onHorizontalDragUpdate: (d) => _setAt(d.localPosition.dx, w),
                  onHorizontalDragEnd: (_) => _drag(false),
                  onHorizontalDragCancel: () => _drag(false),
                  onTapUp: (d) => _setAt(d.localPosition.dx, w),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: (v - widget.min) / _range),
                    duration: _dragging
                        ? Duration.zero
                        : Motion.of(context, Motion.medium),
                    curve: Motion.emphasized,
                    builder: (context, shown, _) =>
                        TweenAnimationBuilder<double>(
                          tween: Tween(end: _dragging ? 1 : 0),
                          duration: Motion.of(context, Motion.fast),
                          curve: Curves.easeOutCubic,
                          builder: (context, lift, _) => CustomPaint(
                            size: Size(w, 34),
                            painter: _TickPainter(
                              fraction: shown,
                              lift: lift,
                              tick: c.fg.withValues(alpha: .16),
                              lit: accent,
                              needle: c.fg,
                            ),
                          ),
                        ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _TickPainter extends CustomPainter {
  const _TickPainter({
    required this.fraction,
    required this.lift,
    required this.tick,
    required this.lit,
    required this.needle,
  });

  /// 刻度两端留给竖针的边距。
  static const inset = 2.0;
  static const _ticks = 40;

  final double fraction, lift;
  final Color tick, lit, needle;

  @override
  void paint(Canvas canvas, Size size) {
    final usable = size.width - inset * 2;
    final base = size.height - 9;
    final paint = Paint();
    for (var k = 0; k <= _ticks; k++) {
      final x = inset + k / _ticks * usable;
      final major = k % 5 == 0;
      final on = k / _ticks <= fraction && fraction > 0;
      final h = on ? (major ? 14.0 : 11.0) : (major ? 11.0 : 7.0);
      paint.color = on ? lit : tick;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - 1, base - h, 2, h),
          const Radius.circular(1),
        ),
        paint,
      );
    }
    final x = inset + fraction * usable;
    final h = 26 + 4 * lift;
    final bottom = size.height - 5 + 2 * lift;
    paint.color = needle;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x - 2, bottom - h, 4, h),
        const Radius.circular(2),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_TickPainter old) =>
      old.fraction != fraction ||
      old.lift != lift ||
      old.tick != tick ||
      old.lit != lit ||
      old.needle != needle;
}
