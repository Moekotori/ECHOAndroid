import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// 小块文字或图标换值：新的从下方升入，旧的向上淡出，同一方向走。
/// [value] 变了才换；[child] 不必自带 key。
class RiseSwap extends StatelessWidget {
  const RiseSwap({
    super.key,
    required this.value,
    required this.child,
    this.alignment = AlignmentDirectional.centerStart,
    this.distance = 10,
  });

  final Object? value;
  final Widget child;
  final AlignmentGeometry alignment;

  /// 升入和淡出走的距离（逻辑像素）。
  final double distance;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.medium),
    reverseDuration: Motion.of(context, Motion.fast),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Motion.exit,
    layoutBuilder: (current, previous) =>
        Stack(alignment: alignment, children: [...previous, ?current]),
    transitionBuilder: (child, a) => AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) {
        final out = a.status == AnimationStatus.reverse;
        final v = a.value.clamp(0.0, 1.0);
        return Opacity(
          opacity: v,
          child: Transform.translate(
            offset: Offset(0, (out ? -distance : distance) * (1 - v)),
            child: child,
          ),
        );
      },
    ),
    child: KeyedSubtree(key: ValueKey(value), child: child),
  );
}
