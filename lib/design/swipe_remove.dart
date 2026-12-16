import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// 向左滑走一行来移除：滑过四成松手即触发，行停在滑出位置，由列表收起或刷新。
///
/// [onRemove] 返回 false（请求失败、队列已变）时行滑回原位。行高收起交给
/// [Presence] 或 [AnimatedRows]，这里不再做一层高度动画。
/// [enabled] 为 false 时不接手势，但保留正在进行的滑出状态，等待中的移除不会被打断。
class SwipeRemove extends StatelessWidget {
  const SwipeRemove({
    super.key,
    required this.id,
    required this.label,
    required this.onRemove,
    this.enabled = true,
    required this.child,
  });

  /// 行的稳定标识；换了标识就是新的一行，滑出状态随之复位。
  final Object id;
  final String label;
  final Future<bool> Function() onRemove;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Dismissible(
      key: ValueKey(id),
      direction: enabled ? DismissDirection.endToStart : DismissDirection.none,
      resizeDuration: null,
      dismissThresholds: const {DismissDirection.endToStart: .4},
      confirmDismiss: (_) {
        HapticFeedback.lightImpact();
        return onRemove();
      },
      background: const SizedBox.shrink(),
      secondaryBackground: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: 24),
          child: Icon(
            Icons.remove_circle_outline_rounded,
            color: c.fg2,
            semanticLabel: label,
          ),
        ),
      ),
      child: child,
    );
  }
}
