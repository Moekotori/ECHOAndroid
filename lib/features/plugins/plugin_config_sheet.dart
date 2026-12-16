import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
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
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() => _invalid = false));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _apply() {
    try {
      widget.controller.importConfiguration(_text.text);
      Navigator.of(context).pop(true);
    } on Object {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetFrame(
        title: l.pluginImportConfig,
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
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                minLines: 5,
                maxLines: 8,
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
          if (_invalid)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
              child: Text(
                l.pluginInvalidConfig,
                style: const TextStyle(fontSize: 13, color: EchoColors.danger),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: l.pluginCancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                SheetButton(
                  label: l.pluginApply,
                  primary: true,
                  onTap: _text.text.trim().isEmpty ? null : _apply,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
