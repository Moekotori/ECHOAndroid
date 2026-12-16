import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';

/// 多选行右侧的圆形勾选标记。[locked] 表示已在目标里、不可再选，显示为灰色实心勾。
class SelectMark extends StatelessWidget {
  const SelectMark({super.key, required this.selected, this.locked = false});

  final bool selected, locked;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final filled = selected || locked;
    return SizedBox(
      width: 44,
      child: Center(
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          curve: Motion.emphasized,
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: locked
                ? c.fg3.withValues(alpha: .35)
                : selected
                ? c.fg
                : const Color(0x00000000),
            border: filled ? null : Border.all(color: c.fg3, width: 1.5),
          ),
          child: AnimatedScale(
            scale: filled ? 1 : .4,
            duration: Motion.of(context, Motion.medium),
            curve: Motion.springOf(context),
            child: AnimatedOpacity(
              opacity: filled ? 1 : 0,
              duration: Motion.of(context, Motion.fast),
              child: Icon(
                Icons.check_rounded,
                size: 15,
                color: locked ? c.fg2 : c.bg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
