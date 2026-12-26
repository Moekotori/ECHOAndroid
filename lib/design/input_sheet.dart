import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/localization.dart';
import 'icon_button.dart';
import 'sheet_button.dart';
import 'sheet_frame.dart';
import 'toast.dart';

/// 只响应主动粘贴。读取期间如果切换了页面、输入内容或选区，保留新状态。
Future<void> pasteIntoField(
  BuildContext context,
  TextEditingController field, {
  int? pasteLimit,
}) async {
  final original = field.value;
  String? text;
  try {
    text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  } on PlatformException {
    // 系统拒绝访问时，保留原文并提示。
  } on MissingPluginException {
    // 当前平台没有剪贴板。
  }
  if (!context.mounted ||
      ModalRoute.isCurrentOf(context) == false ||
      original != field.value) {
    return;
  }
  if (text == null || text.trim().isEmpty) {
    showEchoToast(context, context.l10n.pasteUnavailable);
    return;
  }
  final selection = original.selection;
  final start = selection.isValid ? selection.start : original.text.length;
  final end = selection.isValid ? selection.end : start;
  if (pasteLimit case final limit?
      when original.text.length - (end - start) + text.length > limit) {
    showEchoToast(context, context.l10n.peqTextLimit(limit));
    return;
  }
  field.value = TextEditingValue(
    text: original.text.replaceRange(start, end, text),
    selection: TextSelection.collapsed(offset: start + text.length),
  );
}

/// 直接设置选区时，长文本不会自动滚动。等键盘和错误提示完成布局再显示出错处。
void revealInputError(FocusNode focus, TextEditingController field) {
  final selection = field.selection;
  focus.requestFocus();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final editor = focus.context?.findAncestorStateOfType<EditableTextState>();
    if (editor != null &&
        editor.mounted &&
        editor.widget.controller == field &&
        selection.isValid &&
        field.selection == selection) {
      editor.bringIntoView(selection.extent);
    }
  });
}

/// 键盘上方的输入弹层。横屏空间紧张时，粘贴按钮与提交按钮并排。
class InputSheet extends StatelessWidget {
  const InputSheet({
    super.key,
    required this.title,
    required this.submit,
    required this.onSubmit,
    required this.children,
    this.note,
    this.error,
    this.pasteLimit,
    this.pasteInto,
  });

  final String title, submit;
  final String? note, error;
  final int? pasteLimit;
  final VoidCallback? onSubmit;
  final List<Widget> children;
  final TextEditingController? pasteInto;

  static bool compactOf(BuildContext context) {
    final media = MediaQuery.of(context);
    return media.size.height -
            media.viewInsets.bottom -
            media.padding.vertical <
        264;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final compact = compactOf(context);
    final paste = pasteInto == null
        ? null
        : EchoIconButton(
            label: l.pasteText,
            icon: Icons.content_paste_rounded,
            onTap: () =>
                pasteIntoField(context, pasteInto!, pasteLimit: pasteLimit),
          );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SheetFrame(
        compact: compact,
        title: title,
        note: note == error ? null : note,
        action: compact ? null : paste,
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error case final message?)
              Padding(
                padding: EdgeInsets.fromLTRB(24, compact ? 2 : 8, 24, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, compact ? 4 : 12, 16, 4),
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (compact) ?paste,
                  SheetButton(
                    label: l.cancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  SheetButton(label: submit, primary: true, onTap: onSubmit),
                ],
              ),
            ),
          ],
        ),
        children: [
          KeyedSubtree(
            key: const ValueKey('fields'),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ],
      ),
    );
  }
}
