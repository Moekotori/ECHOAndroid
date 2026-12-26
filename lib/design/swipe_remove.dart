import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'echo_haptics.dart';
import 'single_pointer_guard.dart';

/// 向左滑走一行来移除：滑过四成松手即触发，行停在滑出位置，由列表收起或刷新。
///
/// [onRemove] 返回 false（请求失败、队列已变）时行滑回原位。行高收起交给
/// [Presence] 或 [AnimatedRows]，这里不再做一层高度动画。
/// [enabled] 为 false 时不接手势，但保留正在进行的滑出状态，等待中的移除不会被打断。
class SwipeRemove extends StatefulWidget {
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
  State<SwipeRemove> createState() => _SwipeRemoveState();
}

class _SwipeRemoveState extends State<SwipeRemove> {
  // Dismissible 在系统取消时也可能按滑动距离完成动画。让被取消的这次手势失效，
  // 即便回弹期间又按下了一根手指，旧动画也不能提交删除。
  int _generation = 0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final generation = _generation;
    final id = widget.id;
    return SinglePointerGuard(
      onAbort: () {
        if (widget.enabled) setState(() => _generation++);
      },
      child: Dismissible(
        key: ValueKey((id, generation)),
        direction: widget.enabled
            ? DismissDirection.endToStart
            : DismissDirection.none,
        resizeDuration: null,
        dismissThresholds: const {DismissDirection.endToStart: .4},
        confirmDismiss: (_) async {
          if (!mounted ||
              generation != _generation ||
              widget.id != id ||
              !widget.enabled) {
            return false;
          }
          EchoHaptics.lightImpact(context);
          return widget.onRemove();
        },
        background: const SizedBox.shrink(),
        secondaryBackground: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 24),
            child: Icon(
              Icons.remove_circle_outline_rounded,
              color: c.fg2,
              semanticLabel: widget.label,
            ),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}
