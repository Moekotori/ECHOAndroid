import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/sheet_button.dart';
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
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _apply() {
    final text = _text.text.trim();
    final bands = text.isEmpty ? null : parseParametricEqualizer(text);
    if (text.isNotEmpty && bands == null) {
      setState(() => _invalid = true);
      return;
    }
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
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetFrame(
        title: l10n.peqEditText,
        note: l10n.parametricInputHelp,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: c.fg.withValues(alpha: .06),
                borderRadius: BorderRadius.circular(16),
              ),
              child: TextField(
                controller: _text,
                minLines: 4,
                maxLines: 9,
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
                onChanged: (_) {
                  if (_invalid) setState(() => _invalid = false);
                },
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: _invalid
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
                    child: Text(
                      l10n.parametricInputInvalid,
                      style: TextStyle(
                        fontSize: 12,
                        color: c.isDark
                            ? const Color(0xFFFF9F6B)
                            : const Color(0xFFC2551F),
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: l10n.cancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                SheetButton(label: l10n.save, primary: true, onTap: _apply),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
