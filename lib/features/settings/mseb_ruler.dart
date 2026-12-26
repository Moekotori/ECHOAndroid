import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import 'equalizer_presets.dart';
import 'settings_catalog.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';

/// MSEB 单项参数：一排刻度，中点到当前值之间的刻度点亮，竖针标出位置。
/// 靠近 0 吸附，双击归零；两端的听感词随方向变亮。
class MsebRuler extends StatefulWidget {
  const MsebRuler({super.key, required this.row});
  final MsebBandSetting row;

  @override
  State<MsebRuler> createState() => _MsebRulerState();
}

class _MsebRulerState extends State<MsebRuler> {
  static const _snap = 4.0;
  static const _doubleTap = Duration(milliseconds: 300);
  bool _dragging = false;
  DateTime? _lastTap;

  String get _key => 'mseb.${widget.row.band.name}';

  void _write(double v) {
    final s = SettingsScope.read(context);
    final old = s.number(_key);
    if (v == old) return;
    if (v == 0 && s.flag('haptics')) EchoHaptics.selectionClick(context);
    s.set(_key, v);
  }

  void _setAt(double dx, double width) {
    final usable = width - _RulerPainter.inset * 2;
    var v = (((dx - _RulerPainter.inset) / usable) * 2 - 1) * 100;
    v = v.roundToDouble().clamp(-100.0, 100.0);
    if (v.abs() < _snap) v = 0;
    _write(v);
  }

  void _tap(double dx, double width) {
    final now = DateTime.now();
    final last = _lastTap;
    _lastTap = now;
    if (last != null && now.difference(last) < _doubleTap) {
      _lastTap = null;
      _write(0);
      return;
    }
    _setAt(dx, width);
  }

  void _drag(bool on) => setState(() => _dragging = on);

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final accent = settingsAccent(context);
    final row = widget.row;
    final v = s.number(_key).clamp(-100.0, 100.0);
    double nudge(double d) => (v + d).clamp(-100.0, 100.0);
    final valueStyle = TextStyle(
      fontSize: 15,
      height: 22 / 15,
      color: v == 0 ? c.fg3 : accent,
      fontWeight: v == 0 ? FontWeight.w400 : FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  row.label,
                  style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
                ),
              ),
              AnimatedDefaultTextStyle(
                duration: Motion.of(context, Motion.fast),
                style: valueStyle,
                child: Text(formatGainNumber(v)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(
            slider: true,
            label: row.label,
            value: formatGainNumber(v),
            increasedValue: formatGainNumber(nudge(5)),
            decreasedValue: formatGainNumber(nudge(-5)),
            onIncrease: () => _write(nudge(5)),
            onDecrease: () => _write(nudge(-5)),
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
                  onTapUp: (d) => _tap(d.localPosition.dx, w),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: v),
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
                            painter: _RulerPainter(
                              value: shown,
                              lift: lift,
                              tick: c.fg.withValues(alpha: .16),
                              zero: c.fg3,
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
          const SizedBox(height: 2),
          Row(
            children: [
              _End(row.low, lit: v < 0),
              const Spacer(),
              _End(row.high, lit: v > 0),
            ],
          ),
        ],
      ),
    );
  }
}

class _End extends StatelessWidget {
  const _End(this.text, {required this.lit});
  final String text;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return AnimatedDefaultTextStyle(
      duration: Motion.of(context, Motion.fast),
      style: TextStyle(
        fontSize: 12,
        height: 16 / 12,
        color: lit ? c.fg : c.fg3,
      ),
      child: Text(text),
    );
  }
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter({
    required this.value,
    required this.lift,
    required this.tick,
    required this.zero,
    required this.lit,
    required this.needle,
  });

  /// 刻度两端留给竖针的边距。
  static const inset = 2.0;
  static const _ticks = 40;

  final double value, lift;
  final Color tick, zero, lit, needle;

  @override
  void paint(Canvas canvas, Size size) {
    final usable = size.width - inset * 2;
    final base = size.height - 9;
    final paint = Paint();
    for (var k = 0; k <= _ticks; k++) {
      final t = -100 + k * 200 / _ticks;
      final x = inset + k / _ticks * usable;
      final major = t % 25 == 0;
      final on = t != 0 && t.sign == value.sign && t.abs() <= value.abs();
      final (h, color) = t == 0
          ? (17.0, zero)
          : on
          ? (major ? 14.0 : 11.0, lit)
          : (major ? 11.0 : 7.0, tick);
      paint.color = color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - 1, base - h, 2, h),
          const Radius.circular(1),
        ),
        paint,
      );
    }
    final x = inset + (value + 100) / 200 * usable;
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
  bool shouldRepaint(_RulerPainter old) =>
      old.value != value ||
      old.lift != lift ||
      old.tick != tick ||
      old.zero != zero ||
      old.lit != lit ||
      old.needle != needle;
}
