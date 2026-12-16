import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'motion.dart';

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
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );
  late final _v = CurvedAnimation(parent: _c, curve: Motion.emphasized);
  Timer? _delay;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status != AnimationStatus.dismissed || _delay != null) return;
    if (!widget.play || Motion.reduced(context)) {
      _c.value = 1;
      return;
    }
    // 跟随「减弱动画」：入场和错开的间隔一起缩短。
    _c.duration = Motion.of(context, const Duration(milliseconds: 560));
    final gap = Motion.of(context, const Duration(milliseconds: 55));
    _delay = Timer(gap * widget.order, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _v.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _v,
    child: AnimatedBuilder(
      animation: _v,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 18 * (1 - _v.value)),
        child: child,
      ),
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
      child: AnimatedBuilder(
        animation: v,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 14 * (1 - v.value)),
          child: child,
        ),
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
