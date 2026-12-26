import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';

const _preMin = -12.0;

/// 前级增益：滑轨上标出防削波的建议位置，旁边一键设到建议值。
class EqPreampRow extends StatefulWidget {
  const EqPreampRow({
    super.key,
    required this.value,
    required this.peak,
    required this.onChanged,
  });

  final double value;

  /// 均衡叠加后的最高提升（dB），按实际频响算，不是单段增益。
  final double peak;
  final ValueChanged<double> onChanged;

  @override
  State<EqPreampRow> createState() => _EqPreampRowState();
}

class _EqPreampRowState extends State<EqPreampRow> {
  bool _dragging = false;

  void _set(double dx, double width) {
    final v = (dx / width * -_preMin + _preMin).clamp(_preMin, 0.0);
    final stepped = (v * 2).round() / 2;
    if (stepped != widget.value) {
      if (stepped == 0 || stepped == eqSuggestedPreamp([widget.peak])) {
        EchoHaptics.selectionClick(context);
      }
      widget.onChanged(stepped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final peak = widget.peak;
    final suggest = eqSuggestedPreamp([peak]);
    final needs = peak > .25 && widget.value > suggest;
    final hint = peak <= .25
        ? Text(l10n.eqPreampNoNeed, key: const ValueKey('none'))
        : !needs
        ? Text(l10n.eqPreampEnough, key: const ValueKey('ok'))
        : Row(
            key: ValueKey('suggest$suggest'),
            children: [
              Text(l10n.eqPreampSuggest(formatGain(suggest))),
              const SizedBox(width: 12),
              Pressable(
                scale: .9,
                onTap: () => widget.onChanged(suggest),
                semanticLabel: l10n.eqApplySuggestion,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    l10n.eqApplySuggestion,
                    style: TextStyle(color: c.fg, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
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
                  l10n.preampGain,
                  style: TextStyle(fontSize: 15, color: c.fg),
                ),
              ),
              Text(
                formatGain(widget.value),
                style: TextStyle(
                  fontSize: 14,
                  color: c.fg2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Semantics(
            slider: true,
            label: l10n.preampGain,
            value: formatGain(widget.value),
            increasedValue: formatGain((widget.value + .5).clamp(_preMin, 0)),
            decreasedValue: formatGain((widget.value - .5).clamp(_preMin, 0)),
            onIncrease: () =>
                widget.onChanged((widget.value + .5).clamp(_preMin, 0)),
            onDecrease: () =>
                widget.onChanged((widget.value - .5).clamp(_preMin, 0)),
            child: LayoutBuilder(
              builder: (context, box) {
                final w = box.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) {
                    setState(() => _dragging = true);
                    _set(d.localPosition.dx, w);
                  },
                  onHorizontalDragUpdate: (d) => _set(d.localPosition.dx, w),
                  onHorizontalDragEnd: (_) => setState(() => _dragging = false),
                  onHorizontalDragCancel: () =>
                      setState(() => _dragging = false),
                  onTapUp: (d) => _set(d.localPosition.dx, w),
                  child: SizedBox(
                    height: 30,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: widget.value),
                      duration: _dragging
                          ? Duration.zero
                          : Motion.of(
                              context,
                              const Duration(milliseconds: 520),
                            ),
                      curve: Motion.springOf(context),
                      builder: (context, v, _) => CustomPaint(
                        painter: _RailPainter(
                          value: v,
                          suggest: needs ? suggest : null,
                          colors: c,
                          pressed: _dragging,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 2),
          DefaultTextStyle.merge(
            style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.medium),
              switchInCurve: Motion.emphasized,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .4),
                    end: Offset.zero,
                  ).animate(a),
                  child: child,
                ),
              ),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: SizedBox(
                key: hint.key,
                height: 24,
                child: Align(alignment: Alignment.centerLeft, child: hint),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.value,
    required this.suggest,
    required this.colors,
    required this.pressed,
  });

  final double value;
  final double? suggest;
  final EchoColors colors;
  final bool pressed;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const r = 11.0;
    final left = r, right = size.width - r;
    double x(double v) => left + (v - _preMin) / -_preMin * (right - left);
    final track = RRect.fromLTRBR(
      0,
      cy - 2,
      size.width,
      cy + 2,
      const Radius.circular(2),
    );
    canvas.drawRRect(track, Paint()..color = colors.surfaceHigh);
    final kx = x(value);
    canvas.drawRRect(
      RRect.fromLTRBR(kx, cy - 2, size.width, cy + 2, const Radius.circular(2)),
      Paint()..color = colors.fg2,
    );
    if (suggest case final s?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x(s), cy), width: 2, height: 14),
          const Radius.circular(1),
        ),
        Paint()..color = colors.fg2,
      );
    }
    final kr = pressed ? r * 1.15 : r;
    canvas
      ..drawCircle(
        Offset(kx, cy + 1.5),
        kr,
        Paint()
          ..color = const Color(0x40000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      )
      ..drawCircle(Offset(kx, cy), kr, Paint()..color = colors.fg);
  }

  @override
  bool shouldRepaint(_RailPainter old) =>
      old.value != value ||
      old.suggest != suggest ||
      old.colors != colors ||
      old.pressed != pressed;
}

/// 按住对比原声：按着时临时旁路均衡器，松手恢复。
class EqCompareRow extends StatelessWidget {
  const EqCompareRow({
    super.key,
    required this.holding,
    required this.enabled,
    required this.onHold,
    this.detail,
  });

  final bool holding, enabled;
  final ValueChanged<bool> onHold;

  /// 标题下的说明；默认说的是均衡器。
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final d = Motion.of(context, const Duration(milliseconds: 200));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.eqCompare,
                  style: TextStyle(fontSize: 15, color: c.fg),
                ),
                const SizedBox(height: 3),
                Text(
                  detail ?? l10n.eqCompareDetail,
                  style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: l10n.eqHoldToCompare,
            child: Listener(
              onPointerDown: enabled ? (_) => onHold(true) : null,
              onPointerUp: (_) => onHold(false),
              onPointerCancel: (_) => onHold(false),
              child: AnimatedScale(
                scale: holding ? .95 : 1,
                duration: holding ? Motion.of(context, Motion.fast) : d * 2.2,
                curve: holding ? Curves.easeOutCubic : Motion.springOf(context),
                child: AnimatedContainer(
                  duration: d,
                  curve: Curves.easeOutCubic,
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: holding ? c.fg : c.surfaceHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: d,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: holding ? FontWeight.w600 : FontWeight.w400,
                      color: holding ? c.bg : (enabled ? c.fg : c.fg3),
                    ),
                    child: Text(
                      holding ? l10n.eqListeningOriginal : l10n.eqHoldToCompare,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
