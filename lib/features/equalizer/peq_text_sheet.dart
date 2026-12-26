import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/input_sheet.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../settings/parametric_equalizer.dart';
import '../settings/settings_controller.dart';

/// 以文本查看和粘贴参数滤波器（Equalizer APO 的 PK/LS/HS 写法）。
/// 保存后进入参数模式并打开均衡器；清空文字即删除全部滤波器。
Future<void> showPeqTextSheet(
  BuildContext context,
  SettingsController settings,
) => showEchoSheet<void>(
  context,
  builder: (_) => _PeqTextSheet(settings: settings),
);

class _PeqTextSheet extends StatefulWidget {
  const _PeqTextSheet({required this.settings});

  final SettingsController settings;

  @override
  State<_PeqTextSheet> createState() => _PeqTextSheetState();
}

class _PeqTextSheetState extends State<_PeqTextSheet> {
  late final _text = TextEditingController(
    text: formatParametricEqualizer(peqBandsOf(widget.settings)),
  );
  final _focus = FocusNode();
  String? _error;
  late String _lastText;
  late final bool _hadFilters;

  @override
  void initState() {
    super.initState();
    _lastText = _text.text;
    _hadFilters = _lastText.isNotEmpty;
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
    _text.addListener(() {
      if (_lastText == _text.text) return;
      _lastText = _text.text;
      setState(() => _error = null);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _invalid(PeqInputProblem error, int line, int start, int end) {
    final l = context.l10n;
    final reason = switch (error) {
      PeqInputProblem.type => l.peqTypeHint,
      PeqInputProblem.frequency => l.peqFrequencyHint,
      PeqInputProblem.gain => l.peqGainHint,
      PeqInputProblem.quality => l.peqQualityHint,
      PeqInputProblem.fields => l.peqSyntaxHint,
      PeqInputProblem.count => l.peqLinesHint(peqMaxFilters),
      PeqInputProblem.length => l.peqTextLimit(peqTextLimit),
    };
    setState(
      () => _error = error == PeqInputProblem.length
          ? reason
          : l.peqLineError(line, reason),
    );
    _text.selection = TextSelection(baseOffset: start, extentOffset: end);
    revealInputError(_focus, _text);
  }

  void _apply() {
    final text = _text.text;
    final empty = text.trim().isEmpty;
    final bands = empty
        ? null
        : parseParametricEqualizer(text, onInvalid: _invalid);
    if (!empty && bands == null) return;
    widget.settings.setAll({
      'peqEnabled': true,
      'peqBands': bands == null ? '' : formatParametricEqualizer(bands),
      'eqOn': true,
    });
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final empty = _text.text.trim().isEmpty;
    final compact = InputSheet.compactOf(context);
    return InputSheet(
      title: l10n.peqEditText,
      note: l10n.parametricInputHelp,
      error: _error,
      pasteInto: _text,
      pasteLimit: peqTextLimit,
      submit: empty && _hadFilters ? l10n.peqClearSave : l10n.save,
      onSubmit: empty && !_hadFilters ? null : _apply,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: compact ? 6 : 12,
            ),
            decoration: BoxDecoration(
              color: c.fg.withValues(alpha: .06),
              borderRadius: BorderRadius.circular(16),
            ),
            child: TextField(
              controller: _text,
              focusNode: _focus,
              minLines: compact ? 2 : 4,
              maxLines: compact ? 2 : 9,
              autocorrect: false,
              enableSuggestions: false,
              cursorColor: c.fg,
              style: TextStyle(
                fontSize: 15,
                height: 22 / 15,
                color: c.fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration.collapsed(
                hintText: 'PK 1000 -3 1\nLS 105 4 0.71',
                hintStyle: TextStyle(fontSize: 15, color: c.fg3),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
