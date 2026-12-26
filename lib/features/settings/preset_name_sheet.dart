import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/text_sheet.dart';
import '../../l10n/localization.dart';

/// 个人预设沿用当前模块的名称匹配规则。默认新增，手动输入同名才询问覆盖。
String nextPresetName(String base, Iterable<String> names) {
  final taken = names.map((name) => name.toLowerCase()).toSet();
  var suggestion = base;
  for (var n = 2; taken.contains(suggestion.toLowerCase()); n++) {
    suggestion = '$base $n';
  }
  return suggestion;
}

Future<String?> showPresetNameSheet(
  BuildContext context, {
  required String title,
  required String hint,
  required int maxLength,
  required Iterable<String> names,
  required bool Function(String name) exists,
  String Function(String)? normalize,
  bool full = false,
}) async {
  final l = context.l10n;
  String clean(String value) => normalize?.call(value) ?? value;
  final name = await showTextSheet(
    context,
    title: title,
    initial: '',
    hint: hint,
    maxLength: maxLength,
    suggestion: nextPresetName(l.eqDefaultPresetName, names),
    accepts: (value) =>
        clean(value).isNotEmpty && (!full || exists(clean(value))),
    invalidMessage: full ? l.msebPresetLimit : null,
    confirm: (sheet, value) async {
      final target = clean(value);
      if (!exists(target)) return true;
      return await showEchoDialog<bool>(
            context: sheet,
            builder: (dialog) => AlertDialog(
              scrollable: true,
              title: Text(l.msebReplace),
              content: Text(target),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(l.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: Text(l.eqReplaceAction),
                ),
              ],
            ),
          ) ??
          false;
    },
  );
  return name == null ? null : clean(name);
}
