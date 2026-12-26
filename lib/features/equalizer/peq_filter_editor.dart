import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart' show PlaybackParametricBand;
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/text_sheet.dart';
import '../../design/text_switch.dart';
import '../../l10n/localization.dart';
import '../settings/equalizer_presets.dart';
import '../settings/parametric_equalizer.dart';

const peqTypes = ['PK', 'LS', 'HS'];

String peqTypeLabel(AppLocalizations l10n, String type) => switch (type) {
  'LS' => l10n.peqLowShelf,
  'HS' => l10n.peqHighShelf,
  _ => l10n.peqPeak,
};

/// 选中滤波器的类型和三个数值。数值左右滑动微调，轻点输入精确值。
class PeqFilterEditor extends StatelessWidget {
  const PeqFilterEditor({
    super.key,
    required this.band,
    required this.onChanged,
    required this.onDelete,
    this.haptics = true,
  });

  final PlaybackParametricBand band;
  final ValueChanged<PlaybackParametricBand> onChanged;
  final VoidCallback onDelete;
  final bool haptics;

  void _set({String? type, double? hz, double? gain, double? q}) {
    final next = peqNormalize((
      type: type ?? band.type,
      frequencyHz: hz ?? band.frequencyHz,
      gainDb: gain ?? band.gainDb,
      q: q ?? band.q,
    ));
    if (next != band) onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: TextSwitch(
                  segments: [
                    for (final t in peqTypes) (peqTypeLabel(l10n, t), null),
                  ],
                  index: math.max(0, peqTypes.indexOf(band.type)),
                  onChanged: (i) {
                    if (haptics) EchoHaptics.selectionClick(context);
                    _set(type: peqTypes[i]);
                  },
                ),
              ),
              const Spacer(),
              Pressable(
                scale: .9,
                onTap: onDelete,
                semanticLabel: l10n.remove,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  child: Text(
                    l10n.remove,
                    style: TextStyle(fontSize: 13, color: c.fg3),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: _Scrub(
                  label: l10n.peqFrequency,
                  value: formatHz(band.frequencyHz),
                  format: (v) => formatHz(v.clamp(20, 20000)),
                  // 横向 90 像素一个八度。
                  onScrub: (start, dx) =>
                      _set(hz: start * math.pow(2, dx / 90).toDouble()),
                  start: band.frequencyHz,
                  step: (v, up) => v * math.pow(2, (up ? 1 : -1) / 6),
                  editInitial: peqPlain(band.frequencyHz, 0),
                  rangeHint: l10n.peqFrequencyHint,
                  parse: (t) => _within(t, 20, 20000),
                  onTyped: (v) => _set(hz: v),
                ),
              ),
              Expanded(
                child: _Scrub(
                  label: l10n.peqGain,
                  value: formatGain(band.gainDb),
                  format: (v) => formatGain(v.clamp(-eqMaxGain, eqMaxGain)),
                  onScrub: (start, dx) {
                    final g = start + dx / 24;
                    final next =
                        (g.clamp(-eqMaxGain, eqMaxGain) * 10).roundToDouble() /
                        10;
                    if (haptics &&
                        next.truncate() != band.gainDb.truncate() &&
                        next != band.gainDb) {
                      EchoHaptics.selectionClick(context);
                    }
                    _set(gain: next);
                  },
                  start: band.gainDb,
                  step: (v, up) => v + (up ? .5 : -.5),
                  editInitial: peqPlain(band.gainDb, 1),
                  rangeHint: l10n.peqGainHint,
                  parse: (t) => _within(t, -eqMaxGain, eqMaxGain),
                  onTyped: (v) => _set(gain: v),
                ),
              ),
              Expanded(
                child: _Scrub(
                  label: 'Q',
                  value: band.q.toStringAsFixed(2),
                  format: (v) => v.clamp(.1, 12).toStringAsFixed(2),
                  onScrub: (start, dx) =>
                      _set(q: start * math.pow(2, dx / 140).toDouble()),
                  start: band.q,
                  step: (v, up) => v * (up ? 1.1 : 1 / 1.1),
                  editInitial: peqPlain(band.q, 2),
                  rangeHint: l10n.peqQualityHint,
                  parse: (t) => _within(t, .1, 12),
                  onTyped: (v) => _set(q: v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static double? _within(String text, double min, double max) {
    final v = double.tryParse(text.replaceAll('−', '-').replaceAll('+', ''));
    return v != null && v >= min && v <= max ? v : null;
  }
}

/// 一个能左右滑动调整的数值：上面小字标签，下面数值。
class _Scrub extends StatefulWidget {
  const _Scrub({
    required this.label,
    required this.value,
    required this.start,
    required this.onScrub,
    required this.step,
    required this.format,
    required this.editInitial,
    required this.rangeHint,
    required this.parse,
    required this.onTyped,
  });

  final String label, value, editInitial, rangeHint;

  /// 当前数值，滑动从这里起算。
  final double start;

  /// (起点, 横向累计位移)。
  final void Function(double start, double dx) onScrub;

  /// 读屏的加减一步。
  final double Function(double value, bool up) step;
  final String Function(double value) format;
  final double? Function(String text) parse;
  final ValueChanged<double> onTyped;

  @override
  State<_Scrub> createState() => _ScrubState();
}

class _ScrubState extends State<_Scrub> {
  double? _from;
  double _dx = 0;

  Future<void> _type() async {
    final text = await showTextSheet(
      context,
      title: widget.label,
      initial: widget.editInitial,
      note: widget.rangeHint,
      invalidMessage: widget.rangeHint,
      maxLength: 8,
      accepts: (t) => widget.parse(t) != null,
    );
    if (text == null) return;
    if (widget.parse(text) case final v?) widget.onTyped(v);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final active = _from != null;
    return Semantics(
      slider: true,
      label: widget.label,
      value: widget.value,
      increasedValue: widget.format(widget.step(widget.start, true)),
      decreasedValue: widget.format(widget.step(widget.start, false)),
      onIncrease: () => widget.onTyped(widget.step(widget.start, true)),
      onDecrease: () => widget.onTyped(widget.step(widget.start, false)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _type,
        onHorizontalDragStart: (_) => setState(() {
          _from = widget.start;
          _dx = 0;
        }),
        onHorizontalDragUpdate: (d) {
          final from = _from;
          if (from == null) return;
          _dx += d.delta.dx;
          widget.onScrub(from, _dx);
        },
        onHorizontalDragEnd: (_) => setState(() => _from = null),
        onHorizontalDragCancel: () => setState(() => _from = null),
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
          decoration: BoxDecoration(
            color: c.fg.withValues(alpha: active ? .07 : 0),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.label,
                style: TextStyle(fontSize: 12, height: 16 / 12, color: c.fg3),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  widget.value,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 18,
                    height: 24 / 18,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
