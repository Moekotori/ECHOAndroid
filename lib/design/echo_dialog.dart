import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';

/// 全应用对话框的统一入口：遮罩与弹层一致，对话框从略小处放大淡入，
/// 关闭时轻微缩回淡出。时长跟随「减弱动画」设置。
Future<T?> showEchoDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final c = EchoColors.of(context);
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: c.isDark ? const Color(0x85000000) : const Color(0x4D14141E),
    animationStyle: AnimationStyle(
      duration: Motion.of(context, const Duration(milliseconds: 260)),
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    ),
    builder: (context) => _DialogScale(child: builder(context)),
  );
}

/// 路由自带淡入淡出，这里叠一层缩放：进场 0.94 → 1，退场只缩回到 0.97。
class _DialogScale extends StatelessWidget {
  const _DialogScale({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final forward = animation.status != AnimationStatus.reverse;
        final t = forward
            ? Motion.emphasized.transform(animation.value)
            : Motion.exit.transform(animation.value);
        final from = forward ? .94 : .97;
        return Transform.scale(scale: from + (1 - from) * t, child: child);
      },
    );
  }
}
