import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';
import 'press_highlight.dart';
import 'sheet_frame.dart';

/// 底部浮起的单选弹层。选中后对勾先弹出来，再收起弹层，让用户看清选了什么。
Future<String?> showChoiceSheet(
  BuildContext context, {
  required String title,
  required List<(String, String?)> options,
  required String selected,
  String Function(String)? optionLabel,
  String? note,
  ValueChanged<String>? onAudition,
}) {
  return showEchoSheet<String>(
    context,
    builder: (context) => _ChoiceSheet(
      title: title,
      options: options,
      selected: selected,
      optionLabel: optionLabel,
      note: note,
      onAudition: onAudition,
    ),
  );
}

class _ChoiceSheet extends StatefulWidget {
  const _ChoiceSheet({
    required this.title,
    required this.options,
    required this.selected,
    this.optionLabel,
    this.note,
    this.onAudition,
  });

  final String title;
  final List<(String, String?)> options;
  final String selected;
  final String Function(String)? optionLabel;
  final String? note;
  final ValueChanged<String>? onAudition;

  @override
  State<_ChoiceSheet> createState() => _ChoiceSheetState();
}

class _ChoiceSheetState extends State<_ChoiceSheet> {
  late String _selected = widget.selected;
  Timer? _close;

  void _pick(String v) {
    HapticFeedback.selectionClick();
    setState(() => _selected = v);
    if (widget.onAudition case final audition?) {
      audition(v);
      return;
    }
    _close?.cancel();
    _close = Timer(Motion.of(context, const Duration(milliseconds: 220)), () {
      if (mounted) Navigator.of(context).pop(v);
    });
  }

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final content = SheetFrame(
      title: widget.title,
      note: widget.note,
      action: widget.onAudition == null
          ? null
          : IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonLabel,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (value, detail) in widget.options)
                  PressHighlight(
                    onTap: () => _pick(value),
                    semanticLabel: widget.optionLabel?.call(value) ?? value,
                    child: Semantics(
                      selected: value == _selected,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 52),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.optionLabel?.call(value) ?? value,
                                      style: TextStyle(
                                        fontSize: 16,
                                        height: 22 / 16,
                                        color: c.fg,
                                      ),
                                    ),
                                    if (detail != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          detail,
                                          style: TextStyle(
                                            fontSize: 13,
                                            height: 18 / 13,
                                            color: c.fg2,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              AnimatedScale(
                                scale: value == _selected ? 1 : .5,
                                duration: Motion.of(context, Motion.medium),
                                curve: Motion.springOf(context),
                                child: AnimatedOpacity(
                                  opacity: value == _selected ? 1 : 0,
                                  duration: Motion.of(context, Motion.fast),
                                  child: Icon(
                                    Icons.check_rounded,
                                    size: 22,
                                    color: c.fg,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: content,
    );
  }
}
