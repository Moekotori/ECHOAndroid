import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'motion_transform.dart';

/// 首次出现时淡入并上移，按 [order] 依次错开。
class StaggerIn extends StatefulWidget {
  const StaggerIn({
    super.key,
    required this.order,
    this.play = true,
    required this.child,
  });
  final int order;

  /// 为 false 时直接显示、不播入场。分页列表里旧行用它，换成 [child] 本身会
  /// 让行重建、封面重新加载。
  final bool play;
  final Widget child;

  @override
  State<StaggerIn> createState() => _StaggerInState();
}

class _StaggerInState extends State<StaggerIn>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;
  Animation<double> _v = kAlwaysCompleteAnimation;
  Timer? _delay;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.play || Motion.reduced(context)) {
      _finish();
      return;
    }
    if (!TickerMode.valuesOf(context).enabled) {
      // 开场和引导会预先布局首页，等第一次可见再排入场。
      if (_started) {
        _finish();
      } else {
        _v = kAlwaysDismissedAnimation;
      }
      return;
    }
    if (_started) return;
    _started = true;
    // 跟随「减弱动画」：入场和错开的间隔一起缩短。
    final controller = _c = AnimationController(
      vsync: this,
      duration: Motion.of(context, const Duration(milliseconds: 560)),
    );
    _v = controller.drive(CurveTween(curve: Motion.emphasized));
    final gap = Motion.of(context, const Duration(milliseconds: 55));
    if (widget.order <= 0) {
      controller.forward();
    } else {
      _delay = Timer(gap * widget.order, controller.forward);
    }
  }

  @override
  void didUpdateWidget(StaggerIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.play && !widget.play) _finish();
  }

  void _finish() {
    _started = true;
    _delay?.cancel();
    final controller = _c;
    if (controller == null) {
      _v = kAlwaysCompleteAnimation;
    } else if (!controller.isCompleted) {
      controller.value = 1;
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _v,
    child: MotionTransform.slideY(
      progress: _v,
      map: (value) => 18 * (1 - value),
      child: widget.child,
    ),
  );
}

/// 由列表统一驱动的错开入场：第 [index] 项在共享控制器上占一个时间片。
class ListEntrance extends StatelessWidget {
  const ListEntrance({
    super.key,
    required this.controller,
    required this.index,
    required this.child,
  });

  final Animation<double> controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = (index.clamp(0, 14)) * .045;
    final v = controller.drive(
      CurveTween(
        curve: Interval(
          start,
          (start + .45).clamp(0, 1),
          curve: Motion.emphasized,
        ),
      ),
    );
    return FadeTransition(
      opacity: v,
      child: MotionTransform.slideY(
        progress: v,
        map: (value) => 14 * (1 - value),
        child: child,
      ),
    );
  }
}

/// 分页或「显示更多」追加的行：只有刚追加的那几行错开淡入，往回滚动时
/// 按需重建的旧行不重播。追加时用 [mark] 记下原有行数，行用 [wrap] 包一层。
class AppendReveal {
  int? _from;
  final _since = Stopwatch();

  /// 记下追加前的行数；一小段时间后不再算「刚追加」。
  void mark(int previousCount) {
    _from = previousCount;
    _since
      ..reset()
      ..start();
  }

  Widget wrap(int index, Widget child) {
    final from = _from;
    final fresh =
        from != null && index >= from && _since.elapsedMilliseconds < 1200;
    return StaggerIn(
      order: fresh ? (index - from).clamp(0, 8) : 0,
      play: fresh,
      child: child,
    );
  }
}
