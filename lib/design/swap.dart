import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// 内容换态时旧的淡出、新的淡入。[child] 换成不同类型或不同 key 时触发。
///
/// 加载中与结果、空态与列表这类整块切换用默认的淡入淡出；图标这类小元素
/// 传 [pop]，新内容带轻微回弹放大进入。
class Swap extends StatelessWidget {
  const Swap({
    super.key,
    required this.child,
    this.pop = false,
    this.duration = Motion.medium,
    this.alignment = Alignment.center,
    this.resize = false,
  });

  final Widget child;
  final bool pop;
  final Duration duration;
  final AlignmentGeometry alignment;

  /// 新旧内容高度不同时（列表里的加载条换成结果），高度一并平滑过渡。
  final bool resize;

  @override
  Widget build(BuildContext context) {
    final swap = _switcher(context);
    if (!resize) return swap;
    return AnimatedSize(
      duration: Motion.of(context, duration),
      curve: Motion.emphasized,
      alignment: Alignment.topCenter,
      child: swap,
    );
  }

  Widget _switcher(BuildContext context) {
    final spring = Motion.springOf(context);
    return AnimatedSwitcher(
      duration: Motion.of(context, duration),
      switchInCurve: pop ? Curves.linear : Motion.emphasized,
      switchOutCurve: pop ? Curves.linear : Motion.exit,
      // 约束原样传给内容，换态前后排版与直接放 child 时一致。
      layoutBuilder: (current, previous) => Stack(
        alignment: alignment,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      transitionBuilder: pop
          ? (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: anim.drive(
                  Tween(begin: .5, end: 1.0).chain(CurveTween(curve: spring)),
                ),
                child: child,
              ),
            )
          : AnimatedSwitcher.defaultTransitionBuilder,
      child: child,
    );
  }
}

/// 两态图标（播放/暂停、展开/收起）：换图标时旧的缩小淡出，新的回弹出现。
class SwapIcon extends StatelessWidget {
  const SwapIcon(this.icon, {super.key, this.size, this.color});

  final IconData icon;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) => Swap(
    pop: true,
    child: Icon(icon, key: ValueKey(icon), size: size, color: color),
  );
}

/// 忙碌时出现的细进度条：展开并淡入，结束后收起，不让下方内容突然跳动。
class BusyBar extends StatelessWidget {
  const BusyBar({super.key, required this.busy});

  final bool busy;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Motion.of(context, Motion.fast),
    switchInCurve: Motion.emphasized,
    switchOutCurve: Motion.exit,
    transitionBuilder: (child, anim) => SizeTransition(
      sizeFactor: anim,
      alignment: Alignment.topCenter,
      child: FadeTransition(opacity: anim, child: child),
    ),
    child: busy ? const LinearProgressIndicator() : const SizedBox.shrink(),
  );
}

/// 展开与收起的箭头：向下的箭头转半圈，与 [ExpandReveal] 同一节奏。
class ExpandArrow extends StatelessWidget {
  const ExpandArrow({super.key, required this.open, this.size, this.color});

  final bool open;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? .5 : 0,
    duration: Motion.of(context, Motion.medium),
    curve: Motion.emphasized,
    child: Icon(Icons.expand_more_rounded, size: size, color: color),
  );
}

/// 可展开的一块内容：展开时高度展开、内容淡入，收起时淡出、高度收回。
/// 收起后不再构建 [child]，适合参数面板这类较重的内容。
///
/// 只为自己的开合做高度动画；展开期间内容自身变高变矮直接跟随，所以里面
/// 再套一层 [ExpandReveal] 也不会两层互相追赶。
class ExpandReveal extends StatefulWidget {
  const ExpandReveal({super.key, required this.open, required this.child});

  final bool open;
  final Widget child;

  @override
  State<ExpandReveal> createState() => _ExpandRevealState();
}

class _ExpandRevealState extends State<ExpandReveal>
    with SingleTickerProviderStateMixin {
  // 在 initState 里按首次的开合建好：收起时 build 不碰控制器，懒初始化会
  // 拖到第一次展开，那时再按「已展开」建就跳过了动画。
  late final AnimationController _c;
  late final CurvedAnimation _size, _fade;

  /// 收起过程中继续显示的最后一份内容。
  Widget? _last;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, value: widget.open ? 1 : 0)
      ..addStatusListener(_status);
    _size = CurvedAnimation(
      parent: _c,
      curve: Motion.emphasized,
      reverseCurve: Motion.exit,
    );
    _fade = CurvedAnimation(
      parent: _c,
      curve: const Interval(.25, 1, curve: Curves.easeOut),
      reverseCurve: const Interval(.4, 1, curve: Curves.easeIn),
    );
  }

  @override
  void didUpdateWidget(ExpandReveal old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    _c
      ..duration = Motion.of(context, Motion.medium)
      ..reverseDuration = Motion.of(context, Motion.medium * .8);
    widget.open ? _c.forward() : _c.reverse();
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) {
      setState(() => _last = null);
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.open) _last = widget.child;
    final child = _last;
    if (child == null) return const SizedBox(width: double.infinity);
    return IgnorePointer(
      ignoring: !widget.open,
      child: ExcludeSemantics(
        excluding: !widget.open,
        child: SizeTransition(
          sizeFactor: _size,
          alignment: Alignment.topCenter,
          child: FadeTransition(opacity: _fade, child: child),
        ),
      ),
    );
  }
}
