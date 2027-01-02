import 'package:material_ui/material_ui.dart';

/// 全局动效节奏。所有界面动画从这里取时长与曲线，保持同一种手感。
abstract final class Motion {
  static const fast = Duration(milliseconds: 160);
  static const medium = Duration(milliseconds: 320);
  static const slow = Duration(milliseconds: 520);
  static const tint = Duration(milliseconds: 900);

  /// 快出慢收，用于位移和出现。
  static const emphasized = Cubic(0.2, 0.0, 0.0, 1.0);

  /// 轻微回弹，用于滑块、指示点和按压回弹。
  static const spring = Cubic(0.34, 1.4, 0.64, 1.0);

  static const exit = Curves.easeInCubic;

  /// 系统或设置里关闭动画时返回零时长；设置为「减弱」时缩短到六成。
  static Duration of(BuildContext context, Duration d) {
    if (reduced(context)) return Duration.zero;
    return MotionPreference.calmOf(context) ? d * .6 : d;
  }

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// A zero-duration AnimatedSize can invalidate layout synchronously when a
  /// library update or a change in screen size changes the child's dimensions.
  static Widget resize(
    BuildContext context, {
    Key? key,
    Duration duration = medium,
    AlignmentGeometry alignment = Alignment.center,
    required Widget child,
  }) {
    final time = of(context, duration);
    if (time == Duration.zero) {
      return key == null ? child : KeyedSubtree(key: key, child: child);
    }
    return AnimatedSize(
      key: key,
      duration: time,
      curve: emphasized,
      alignment: alignment,
      child: child,
    );
  }

  /// 「减弱」时不要回弹，用平滑减速代替。
  static Curve springOf(BuildContext context) =>
      MotionPreference.calmOf(context) ? emphasized : spring;
}

/// 设置里的「动画：减弱」。由应用装配处放在最外层。
class MotionPreference extends InheritedWidget {
  const MotionPreference({super.key, required this.calm, required super.child});
  final bool calm;

  static bool calmOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MotionPreference>()?.calm ??
      false;

  @override
  bool updateShouldNotify(MotionPreference old) => old.calm != calm;
}
