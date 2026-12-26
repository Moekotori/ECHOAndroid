import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/localization.dart';
import 'colors.dart';
import 'pressable.dart';
import 'input_sheet.dart';
import 'sheet_frame.dart';

/// 底部浮起的单行输入弹层，例如修改本机名称。
/// 返回去掉首尾空白后的新文字；取消、留空或没有改动时返回 null。
/// [allowEmpty] 为真时可以保存空文字；[accepts] 返回假时不能保存。
/// [maxLines] 大于 1 时输入框随内容长高，回车换行，只能点保存提交。
Future<String?> showTextSheet(
  BuildContext context, {
  required String title,
  required String initial,
  String? note,
  String? hint,
  String? suggestion,
  String? invalidMessage,
  Future<bool> Function(BuildContext, String)? confirm,
  int maxLength = 32,
  bool allowEmpty = false,
  bool Function(String value)? accepts,
  int maxLines = 1,
}) => showEchoSheet<String>(
  context,
  builder: (_) => _TextSheet(
    title: title,
    initial: initial,
    note: note,
    hint: hint,
    suggestion: suggestion,
    invalidMessage: invalidMessage,
    confirm: confirm,
    maxLength: maxLength,
    allowEmpty: allowEmpty,
    accepts: accepts,
    maxLines: maxLines,
  ),
);

class _TextSheet extends StatefulWidget {
  const _TextSheet({
    required this.title,
    required this.initial,
    required this.maxLength,
    required this.allowEmpty,
    this.maxLines = 1,
    this.note,
    this.hint,
    this.suggestion,
    this.invalidMessage,
    this.confirm,
    this.accepts,
  });

  final String title, initial;
  final String? note, hint, suggestion, invalidMessage;
  final Future<bool> Function(BuildContext, String)? confirm;
  final int maxLength, maxLines;
  final bool allowEmpty;
  final bool Function(String value)? accepts;

  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  // 打开时全选，直接输入就是替换。
  late final _draft = widget.suggestion ?? widget.initial;
  late final _text = TextEditingController(text: _draft)
    ..selection = TextSelection(baseOffset: 0, extentOffset: _draft.length);

  bool _confirming = false;
  String get _value => _text.text.trim();
  bool get _canSave =>
      (widget.allowEmpty || _value.isNotEmpty) &&
      _value != widget.initial &&
      (widget.accepts?.call(_value) ?? true);

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_canSave || _confirming || ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final value = _value;
    if (widget.confirm case final confirm?) {
      _confirming = true;
      try {
        if (!await confirm(context, value)) return;
      } finally {
        _confirming = false;
      }
      if (!mounted ||
          ModalRoute.isCurrentOf(context) == false ||
          value != _value) {
        return;
      }
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final canSave = _canSave;
    return InputSheet(
      title: widget.title,
      note: widget.note,
      submit: l10n.save,
      onSubmit: canSave ? _save : null,
      error: !canSave && _value.isNotEmpty && _value != widget.initial
          ? widget.invalidMessage
          : null,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: EdgeInsets.only(
              left: 16,
              right: 6,
              top: widget.maxLines > 1 ? 14 : 0,
              bottom: widget.maxLines > 1 ? 14 : 0,
            ),
            decoration: BoxDecoration(
              color: c.fg.withValues(alpha: .06),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    autocorrect: false,
                    minLines: 1,
                    maxLines: widget.maxLines,
                    keyboardType: widget.maxLines > 1
                        ? TextInputType.multiline
                        : TextInputType.text,
                    textInputAction: widget.maxLines > 1
                        ? TextInputAction.newline
                        : TextInputAction.done,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(widget.maxLength),
                    ],
                    onSubmitted: widget.maxLines > 1 ? null : (_) => _save(),
                    cursorColor: c.fg,
                    style: TextStyle(fontSize: 16, color: c.fg),
                    decoration: InputDecoration.collapsed(
                      hintText: widget.hint ?? widget.initial,
                      hintStyle: TextStyle(fontSize: 16, color: c.fg3),
                    ),
                  ),
                ),
                AnimatedOpacity(
                  opacity: _text.text.isEmpty ? 0 : 1,
                  duration: const Duration(milliseconds: 160),
                  child: Pressable(
                    scale: .85,
                    semanticLabel: l10n.clearText,
                    onTap: _text.text.isEmpty ? null : _text.clear,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(Icons.cancel_rounded, size: 18, color: c.fg3),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
