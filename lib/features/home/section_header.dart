import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.action,
    this.onAction,
    this.expanded,
    this.onToggle,
  });
  final String title;
  final String? action;
  final VoidCallback? onAction;

  /// 给出 [expanded] 与 [onToggle] 时整行可点，标题后跟一个随状态转动的细箭头。
  final bool? expanded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final foldable = expanded != null && onToggle != null;
    final heading = Text(
      title,
      style: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: -.4,
        color: c.fg,
      ),
    );
    return Padding(
      // 可折叠时点击区上下各多出 4，顶部让回去，标题位置不变。
      padding: EdgeInsets.fromLTRB(
        16,
        c.springChime ? 14 : (foldable ? 24 : 28),
        10,
        0,
      ),
      child: Row(
        children: [
          if (c.springChime) ...[
            const SpringArt('bell', width: 23, height: 23),
            const SizedBox(width: 6),
          ],
          if (foldable)
            Expanded(
              child: Pressable(
                onTap: onToggle,
                scale: .98,
                semanticLabel:
                    '$title, ${expanded! ? context.l10n.collapse : context.l10n.expand}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Flexible(child: heading),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: expanded! ? 0 : -.25,
                        duration: Motion.medium,
                        curve: Motion.emphasized,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: c.fg3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(child: heading),
          if (action != null)
            Pressable(
              onTap: onAction,
              scale: .92,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(action!, style: TextStyle(fontSize: 13, color: c.fg2)),
                    Icon(Icons.chevron_right_rounded, size: 17, color: c.fg2),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
