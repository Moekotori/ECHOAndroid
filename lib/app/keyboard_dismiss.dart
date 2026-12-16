import 'package:material_ui/material_ui.dart';

/// 全局收键盘：点空白处，或手指拖动任意竖向列表时，让正在输入的框失焦。
///
/// 等同于每个列表都设 `keyboardDismissBehavior: onDrag`，外加点空白收起。
/// 多行输入框自己内部的滚动不算，免得翻看长文本时键盘被收掉。
class KeyboardDismiss extends StatelessWidget {
  const KeyboardDismiss({super.key, required this.child});
  final Widget child;

  static bool _inEditable(BuildContext? context) =>
      context != null &&
      (context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null);

  static void _dismiss() {
    final focus = FocusManager.instance.primaryFocus;
    if (_inEditable(focus?.context)) focus!.unfocus();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: (n) {
          if (n.dragDetails != null &&
              axisDirectionToAxis(n.metrics.axisDirection) == Axis.vertical &&
              !_inEditable(n.context)) {
            _dismiss();
          }
          return false;
        },
        // 子控件的点击先赢，只有点在不接手势的空白处才轮到这里。
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _dismiss,
          child: child,
        ),
      );
}
