import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';
import 'pressable.dart';
import 'glass.dart';

/// 圆角搜索框：放大镜、输入、有字时淡入的清除钮。
class EchoSearchField extends StatelessWidget {
  const EchoSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.maxLength,
  });

  final TextEditingController controller;
  final String hint;
  final FocusNode? focusNode;

  /// Also called with an empty string when the clear button is pressed.
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final int? maxLength;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return GlassCard(
      height: 44,
      padding: const EdgeInsets.only(left: 13, right: 4),
      radius: 14,
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 20, color: c.fg3),
          const SizedBox(width: 8),
          Expanded(
            // 自带透明 Material，推入的子页面不在 Scaffold 里也能输入。
            child: Material(
              type: MaterialType.transparency,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                autofocus: autofocus,
                inputFormatters: [
                  if (maxLength case final limit?)
                    LengthLimitingTextInputFormatter(limit),
                ],
                textInputAction: TextInputAction.search,
                autocorrect: false,
                cursorColor: c.fg,
                style: TextStyle(fontSize: 15.5, color: c.fg),
                decoration: InputDecoration.collapsed(
                  hintText: hint,
                  hintStyle: TextStyle(fontSize: 15.5, color: c.fg3),
                ),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final has = controller.text.isNotEmpty;
              return AnimatedScale(
                scale: has ? 1 : .6,
                duration: Motion.of(context, Motion.fast),
                curve: Motion.springOf(context),
                child: AnimatedOpacity(
                  opacity: has ? 1 : 0,
                  duration: Motion.of(context, Motion.fast),
                  child: IgnorePointer(
                    ignoring: !has,
                    child: Pressable(
                      scale: .86,
                      onTap: () {
                        controller.clear();
                        onChanged?.call('');
                      },
                      semanticLabel: MaterialLocalizations.of(
                        context,
                      ).deleteButtonTooltip,
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(
                          Icons.cancel_rounded,
                          size: 18,
                          color: c.fg3,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
