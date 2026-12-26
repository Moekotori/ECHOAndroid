import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/commit_slider.dart';
import '../../../design/echo_switch.dart';
import '../../../l10n/localization.dart';
import 'dsp_value_dialog.dart';

const dspReadout = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  fontSize: 13,
  fontWeight: FontWeight.w600,
);

String dspDb(double value) =>
    '${value >= .05 ? '+' : ''}${value.abs() < .05 ? '0.0' : value.toStringAsFixed(1)} dB';

String dspFrequency(double hz) => '${hz.round()} Hz';

class DspSettingRow extends StatelessWidget {
  const DspSettingRow({
    super.key,
    required this.title,
    required this.trailing,
    this.onTap,
  });

  final String title;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 50),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Align(alignment: Alignment.centerRight, child: trailing),
          ),
        ],
      ),
    ),
  );
}

class DspChoiceValue extends StatelessWidget {
  const DspChoiceValue(this.value, {super.key});
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: c.fg2),
          ),
        ),
        const SizedBox(width: 4),
        Icon(Icons.chevron_right_rounded, size: 19, color: c.fg2),
      ],
    );
  }
}

class DspSwitchRow extends StatelessWidget {
  const DspSwitchRow(this.title, this.value, this.onChanged, {super.key});

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => DspSettingRow(
    title: title,
    trailing: DspPowerSwitch(
      title: title,
      value: value,
      onChanged: onChanged,
      accent: EchoColors.of(context).tintInk(257),
    ),
  );
}

class DspPowerSwitch extends StatelessWidget {
  const DspPowerSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final Color accent;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    excludeFromSemantics: true,
    borderRadius: BorderRadius.circular(14),
    onTap: onChanged == null ? null : () => onChanged!(!value),
    child: SizedBox(
      width: 60,
      height: 48,
      child: Center(
        child: Semantics(
          label: title,
          child: EchoSwitch(
            value: value,
            onChanged: onChanged,
            activeColor: accent,
          ),
        ),
      ),
    ),
  );
}

/// The slider keeps the draft local and sends one absolute write on release.
class DspSlider extends StatefulWidget {
  const DspSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onCommit,
    this.step = .1,
    this.logarithmic = false,
    this.displayScale = 1,
    this.automatic = false,
  });

  final String label;
  final double value, min, max, step, displayScale;
  final String Function(double) format;
  final ValueChanged<double>? onCommit;
  final bool logarithmic, automatic;
  Object get _target => (label, min, max, step, logarithmic, displayScale);

  @override
  State<DspSlider> createState() => _DspSliderState();
}

class _DspSliderState extends State<DspSlider> {
  double? _draft;

  double _normalize(double value) =>
      ((value / widget.step).round() * widget.step).clamp(
        widget.min,
        widget.max,
      );

  double _decode(double value) {
    final raw = widget.logarithmic
        ? widget.min * math.pow(widget.max / widget.min, value)
        : value;
    return _normalize(raw);
  }

  void _commit(double value) {
    if (widget.automatic || (value - widget.value).abs() > widget.step * .01) {
      widget.onCommit?.call(value);
    }
  }

  Future<void> _editExact() async {
    final value = await showDspValueDialog(
      context,
      label: widget.label,
      value: widget.value,
      min: widget.min,
      max: widget.max,
      step: widget.step,
      scale: widget.displayScale,
      format: widget.format,
    );
    if (mounted && value != null) _commit(_normalize(value));
  }

  double _encode(double value) {
    final clamped = value.clamp(widget.min, widget.max);
    return widget.logarithmic
        ? math.log(clamped / widget.min) / math.log(widget.max / widget.min)
        : clamped.toDouble();
  }

  @override
  void didUpdateWidget(covariant DspSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onCommit == null || widget._target != oldWidget._target) {
      _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final accent = c.tintInk(257);
    final value = _draft ?? widget.value;
    final commit = widget.onCommit;
    final readout = widget.automatic && _draft == null
        ? context.l10n.pcDspAuto
        : widget.format(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(widget.label, style: TextStyle(color: c.fg2)),
              ),
              TextButton(
                onPressed: commit == null ? null : _editExact,
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: accent,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(readout, style: dspReadout),
                    if (commit != null) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.edit_rounded, size: 13),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: accent,
            inactiveTrackColor: c.hair,
            thumbColor: accent,
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 17),
          ),
          child: Semantics(
            label: widget.label,
            child: CommitSlider(
              target: widget._target,
              min: widget.logarithmic ? 0 : widget.min,
              max: widget.logarithmic ? 1 : widget.max,
              value: _encode(value),
              semanticFormatterCallback: (v) => widget.format(_decode(v)),
              onPreview: (v) => setState(() => _draft = _decode(v)),
              onCancel: () => setState(() => _draft = null),
              onCommit: commit == null
                  ? null
                  : (v) {
                      final next = _decode(v);
                      setState(() => _draft = null);
                      _commit(next);
                    },
            ),
          ),
        ),
      ],
    );
  }
}
