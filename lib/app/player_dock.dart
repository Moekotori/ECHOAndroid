import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/echo_haptics.dart';
import '../design/motion.dart';
import '../design/pressable.dart';
import '../design/single_pointer_guard.dart';
import '../features/player/mini_player.dart';
import 'nav_bar.dart';
import '../l10n/localization.dart';

/// 底部悬浮坞：迷你播放条在上、导航胶囊在下，可折叠成只剩播放条。
///
/// 导航末尾的箭头键收起导航，折叠后播放条末尾露出箭头键展开。
/// 手势：在坞上向下拖收起导航，向上拖展开；已展开时上滑播放条打开播放页。
/// 拖动过程中导航跟手收放，松手按位置和速度落到最近的状态。
class PlayerDock extends StatefulWidget {
  const PlayerDock({
    super.key,
    required this.collapsed,
    required this.player,
    required this.nav,
    this.onOpenPlayer,
    this.onManualFold,
  });

  /// 折叠状态由外壳持有，只随手势改变。
  final ValueNotifier<bool> collapsed;

  /// 传入的 trailing 是折叠/展开键，分别嵌在播放条和导航的末尾。
  final Widget Function(Widget trailing) player;
  final Widget Function(Widget trailing) nav;
  final VoidCallback? onOpenPlayer;
  final VoidCallback? onManualFold;

  static const gap = 8.0;

  /// 展开时的总高度，外壳据此给页面留出底部空间。
  static const expandedHeight = MiniPlayer.height + gap + EchoNavBar.height;

  @override
  State<PlayerDock> createState() => _PlayerDockState();
}

class _PlayerDockState extends State<PlayerDock>
    with SingleTickerProviderStateMixin {
  /// 0 为展开，1 为折叠。
  late final _t = AnimationController.unbounded(
    vsync: this,
    value: widget.collapsed.value ? 1 : 0,
  );
  bool _dragging = false;
  bool _cancelled = false;
  double _dragDy = 0;

  static const _travel = EchoNavBar.height + PlayerDock.gap;

  @override
  void initState() {
    super.initState();
    widget.collapsed.addListener(_sync);
  }

  @override
  void didUpdateWidget(PlayerDock old) {
    super.didUpdateWidget(old);
    if (old.collapsed != widget.collapsed) {
      old.collapsed.removeListener(_sync);
      widget.collapsed.addListener(_sync);
      _sync();
    }
  }

  @override
  void dispose() {
    widget.collapsed.removeListener(_sync);
    _t.dispose();
    super.dispose();
  }

  /// 展开略带回弹；「减弱」时临界阻尼，不越过终点。
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 220,
    damping: 21,
  );
  static final _calm = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 220,
  );

  /// 落到当前状态。[velocity] 是松手时的速度（每秒走过几个全程，向下为正），
  /// 弹簧从手指的位置和速度接着走，松手那一帧不顿。
  void _sync([double velocity = 0]) {
    if (_dragging) return;
    final target = widget.collapsed.value ? 1.0 : 0.0;
    if (Motion.reduced(context)) {
      _t.value = target;
      return;
    }
    _t.animateWith(
      SpringSimulation(
        MotionPreference.calmOf(context) ? _calm : _spring,
        _t.value,
        target,
        velocity.clamp(-4.0, 4.0),
        tolerance: const Tolerance(distance: .001, velocity: .01),
      ),
    );
  }

  void _set(bool collapsed, [double velocity = 0]) {
    widget.onManualFold?.call();
    if (widget.collapsed.value != collapsed) EchoHaptics.selectionClick(context);
    widget.collapsed.value = collapsed;
    _sync(velocity);
  }

  void _start(DragStartDetails _) {
    _dragging = true;
    _dragDy = 0;
    _t.stop();
  }

  void _update(DragUpdateDetails d) {
    _dragDy += d.primaryDelta!;
    final next = _t.value + d.primaryDelta! / _travel;
    // 超出两端时加阻尼，手感不至于撞墙。
    _t.value = next.clamp(-.08, 1.08) == next
        ? next
        : _t.value + d.primaryDelta! / _travel * .25;
  }

  void _cancel() {
    if (!_dragging) return;
    _dragging = false;
    _dragDy = 0;
    _sync();
  }

  void _end(DragEndDetails d) {
    if (_cancelled) return _cancel();
    _dragging = false;
    final v = d.primaryVelocity ?? 0;
    final wasCollapsed = widget.collapsed.value;
    // 展开状态下明显上滑：打开播放页。
    if (!wasCollapsed && (_dragDy < -28 || v < -700)) {
      _set(false);
      widget.onOpenPlayer?.call();
      return;
    }
    final collapse = v.abs() > 500 ? v > 0 : _t.value > .5;
    _set(collapse, v / _travel);
  }

  @override
  Widget build(BuildContext context) {
    // 播放条和导航各只构建一次，折叠进度只驱动外面的位移、裁剪和透明度，
    // 拖动和回弹的每一帧不重建它们。
    final player = widget.player(
      // 折叠后播放条末尾露出展开键，宽度随折叠进度让出。
      AnimatedBuilder(
        animation: _t,
        builder: (context, child) {
          final folded = _t.value.clamp(0.0, 1.0);
          return ClipRect(
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: folded,
              child: IgnorePointer(
                ignoring: _t.value < .5,
                child: Opacity(
                  opacity: Curves.easeIn.transform(folded),
                  child: child,
                ),
              ),
            ),
          );
        },
        child: DockFoldButton(collapsed: true, onTap: () => _set(false)),
      ),
    );
    final nav = widget.nav(
      DockFoldButton(collapsed: false, onTap: () => _set(true)),
    );
    return SinglePointerGuard(
      onBegin: () => _cancelled = false,
      onAbort: () => _cancelled = true,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: _start,
        onVerticalDragUpdate: _update,
        onVerticalDragEnd: _end,
        onVerticalDragCancel: _cancel,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 折叠到底再往下拉时播放条也稍微跟一点，表示已到头。
            AnimatedBuilder(
              animation: _t,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, _t.value > 1 ? (_t.value - 1) * _travel : 0),
                child: child,
              ),
              child: player,
            ),
            AnimatedBuilder(
              animation: _t,
              builder: (context, child) {
                final t = _t.value;
                final shown = (1 - t).clamp(0.0, 1.0);
                // 不裁剪：导航边缘的阴影要露出来，折叠时它已经淡出。
                return Align(
                  alignment: Alignment.topCenter,
                  heightFactor: shown,
                  child: Padding(
                    padding: const EdgeInsets.only(top: PlayerDock.gap),
                    child: IgnorePointer(
                      ignoring: t > .5,
                      child: Opacity(
                        opacity: Curves.easeOut.transform(
                          (1 - t * 1.4).clamp(0.0, 1.0),
                        ),
                        child: Transform.scale(
                          scale: .9 + .1 * shown,
                          alignment: Alignment.topCenter,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: nav,
            ),
          ],
        ),
      ),
    );
  }
}

/// 折叠/展开键：嵌在胶囊末尾的细箭头，前面一道短竖线和主体内容隔开。
class DockFoldButton extends StatelessWidget {
  const DockFoldButton({
    super.key,
    required this.collapsed,
    required this.onTap,
  });
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 2),
        Container(width: 1, height: 22, color: c.hair),
        Pressable(
          scale: .82,
          semanticLabel: collapsed
              ? context.l10n.expandNavigation
              : context.l10n.collapseNavigation,
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 44,
            child: Icon(
              collapsed
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 22,
              color: c.fg3,
            ),
          ),
        ),
      ],
    );
  }
}
