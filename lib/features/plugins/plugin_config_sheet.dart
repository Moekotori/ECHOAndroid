import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/input_sheet.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';

/// 粘贴一份自定义配置并应用。配置整体校验通过才生效；应用成功时返回 true。
Future<bool> showPluginConfigSheet(
  BuildContext context,
  PluginController controller,
) async =>
    await showEchoSheet<bool>(
      context,
      builder: (_) => _ConfigSheet(controller: controller),
    ) ??
    false;

/// 删除插件前的确认弹层。确认时返回 true。
Future<bool> confirmPluginDelete(BuildContext context, String name) async =>
    await showEchoSheet<bool>(
      context,
      builder: (context) {
        final l = context.l10n;
        return SheetFrame(
          title: l.pluginDeleteConfirm,
          note: name,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SheetButton(
                    label: l.pluginCancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  SheetButton(
                    label: l.pluginConfirmDelete,
                    danger: true,
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ) ??
    false;

class _ConfigSheet extends StatefulWidget {
  const _ConfigSheet({required this.controller});
  final PluginController controller;

  @override
  State<_ConfigSheet> createState() => _ConfigSheetState();
}

class _ConfigSheetState extends State<_ConfigSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String _lastText = '';
  String? _error;

  @override
  void initState() {
    super.initState();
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

  void _apply() {
    final l = context.l10n;
    final text = _text.text;
    try {
      widget.controller.importConfiguration(text);
      Navigator.of(context).pop(true);
    } on FormatException catch (error) {
      final offset = error.offset;
      if (offset != null &&
          error.source == text &&
          offset >= 0 &&
          offset <= text.length) {
        final prefix = text.substring(0, offset);
        final line = '\n'.allMatches(prefix).length + 1;
        final column =
            prefix.substring(prefix.lastIndexOf('\n') + 1).characters.length +
            1;
        setState(() => _error = l.pluginConfigJsonError(line, column));
        _text.selection = TextSelection.collapsed(offset: offset);
      } else {
        setState(
          () => _error = '${l.pluginInvalidConfig} · ${l.pluginConfigFormat}',
        );
      }
      revealInputError(_focus, _text);
    } on Exception {
      setState(() => _error = l.pluginInvalidConfig);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final compact = InputSheet.compactOf(context);
    return InputSheet(
      title: l.pluginImportConfig,
      submit: l.pluginApply,
      onSubmit: _text.text.trim().isEmpty ? null : _apply,
      error: _error,
      pasteInto: _text,
      pasteLimit: 262144,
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
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              minLines: compact ? 2 : 5,
              maxLines: compact ? 2 : 8,
              inputFormatters: [LengthLimitingTextInputFormatter(262144)],
              cursorColor: c.fg,
              style: TextStyle(fontSize: 14, height: 20 / 14, color: c.fg),
              decoration: InputDecoration.collapsed(
                hintText: l.pluginConfigHint,
                hintStyle: TextStyle(fontSize: 14, color: c.fg3),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
