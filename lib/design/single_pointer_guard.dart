import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/widgets.dart';

/// 单指手势从 [onBegin] 开始。系统收走触摸或第二根手指按下时，先调用 [onAbort]。
///
/// Flutter 的拖动识别器在指针取消时也走「结束」回调，分不出松手和被打断；
/// 这里的监听先于识别器收到事件，先把这次拖动作废，随后的结束回调就不会误提交。
class SinglePointerGuard extends StatefulWidget {
  const SinglePointerGuard({
    super.key,
    this.onBegin,
    required this.onAbort,
    this.onFinish,
    required this.child,
  });

  final VoidCallback? onBegin;
  final VoidCallback onAbort;

  /// 所有触点都已离开，包括取消后的最后一个触点。
  final VoidCallback? onFinish;
  final Widget child;

  @override
  State<SinglePointerGuard> createState() => _SinglePointerGuardState();
}

class _SinglePointerGuardState extends State<SinglePointerGuard> {
  final _down = <int>{};
  bool _aborted = false;

  void _abort() {
    if (_aborted) return;
    _aborted = true;
    widget.onAbort();
  }

  // 侧栏拖出、队列行左移后，第二指可能已落在原控件的命中区域之外。
  // 只在触摸期间观察额外按下，不参与其他控件的手势竞争。
  void _otherPointer(PointerEvent event) {
    if (event is PointerDownEvent && !_down.contains(event.pointer)) _abort();
  }

  void _begin(PointerDownEvent event) {
    if (_down.isEmpty) {
      _aborted = false;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_otherPointer);
      widget.onBegin?.call();
    }
    _down.add(event.pointer);
    if (_down.length > 1) _abort();
  }

  void _finish(PointerEvent event) {
    if (!_down.remove(event.pointer) || _down.isNotEmpty) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_otherPointer);
    widget.onFinish?.call();
  }

  @override
  void dispose() {
    if (_down.isNotEmpty) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_otherPointer);
      // 切歌或换页面会先销毁控件，抬手仍可能沿按下时的命中路径送达。
      _down.clear();
      _aborted = true;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    // 子手势也能从文字和按钮之间的留白开始，监听器必须收到同一处的取消事件。
    behavior: HitTestBehavior.translucent,
    onPointerDown: _begin,
    onPointerUp: _finish,
    onPointerCancel: (e) {
      _abort();
      _finish(e);
    },
    child: widget.child,
  );
}
