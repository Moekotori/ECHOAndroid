import 'package:material_ui/material_ui.dart';

import '../../../l10n/localization.dart';
import '../../../design/echo_dialog.dart';

Future<double?> showDspValueDialog(
  BuildContext context, {
  required String label,
  required double value,
  required double min,
  required double max,
  required double step,
  required double scale,
  required String Function(double) format,
}) {
  final scaledStep = step * scale;
  final digits = scaledStep >= 1 ? 0 : (scaledStep >= .1 ? 1 : 2);
  return showEchoDialog<double>(
    context: context,
    builder: (_) => _DspValueDialog(
      label: label,
      initial: (value * scale).toStringAsFixed(digits),
      range: '${format(min)}  –  ${format(max)}',
      min: min,
      max: max,
      scale: scale,
    ),
  );
}

class _DspValueDialog extends StatefulWidget {
  const _DspValueDialog({
    required this.label,
    required this.initial,
    required this.range,
    required this.min,
    required this.max,
    required this.scale,
  });

  final String label, initial, range;
  final double min, max, scale;

  @override
  State<_DspValueDialog> createState() => _DspValueDialogState();
}

class _DspValueDialogState extends State<_DspValueDialog> {
  late final _text = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initial,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.initial.length,
      ),
    ),
  );
  bool _invalid = false;

  void _apply() {
    final text = _text.text.trim().replaceAll('−', '-').replaceAll(',', '.');
    final parsed = double.tryParse(text);
    final value = parsed == null ? null : parsed / widget.scale;
    if (value == null ||
        !value.isFinite ||
        value < widget.min - 1e-6 ||
        value > widget.max + 1e-6) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(value.clamp(widget.min, widget.max).toDouble());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.label),
      scrollable: true,
      content: TextField(
        controller: _text,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _apply(),
        onChanged: (_) {
          if (_invalid) setState(() => _invalid = false);
        },
        decoration: InputDecoration(
          labelText: l10n.pcDspEditValue,
          helperText: widget.range,
          errorText: _invalid ? l10n.pcDspValueInvalid : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _apply, child: Text(l10n.apply)),
      ],
    );
  }
}
