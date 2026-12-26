import 'dart:async';

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'glass.dart';
import 'motion.dart';

/// 底栏上方的轻提示。由应用外壳放置一次，页面用 [showEchoToast] 调用。
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.bottom, required this.child});
  final double bottom;
  final Widget child;

  @override
  State<ToastHost> createState() => _ToastHostState();
}

/// 轻提示。给了 [icon] 时显示为带图标徽章的毛玻璃卡片，[detail] 是第二行说明，
/// [accent] 为徽章颜色；只有 [message] 时是一行深色胶囊。
void showEchoToast(
  BuildContext context,
  String message, {
  IconData? icon,
  String? detail,
  Color? accent,
}) => context.findAncestorStateOfType<_ToastHostState>()?._show(
  _Toast(message, icon: icon, detail: detail, accent: accent),
);

class _Toast {
  _Toast(this.message, {this.icon, this.detail, this.accent});
  final String message;
  final IconData? icon;
  final String? detail;
  final Color? accent;
  bool get rich => icon != null;
}

/// 出现：略欠阻尼的弹簧，升起时带一点点越过；收起：临界阻尼，干脆不回弹。
/// 两者都从当前位置和速度接续，连续触发或中途收起都不会跳帧。
const _enter = SpringDescription(mass: 1, stiffness: 340, damping: 27);
const _leave = SpringDescription(mass: 1, stiffness: 420, damping: 41);

class _ToastHostState extends State<ToastHost>
    with SingleTickerProviderStateMixin {
  _Toast _toast = _Toast('');

  /// 从隐藏状态重新出现时换一张新卡片，宽度和内容不从上一条过渡。
  int _epoch = 0;

  /// 0 为隐藏，1 为完全出现；弹簧可能略超过 1。
  late final _t = AnimationController.unbounded(vsync: this);
  Timer? _timer;

  void _drive(double target, SpringDescription spring) {
    if (Motion.reduced(context)) {
      _t.value = target;
      return;
    }
    _t.animateWith(
      SpringSimulation(
        MotionPreference.calmOf(context) ? _leave : spring,
        _t.value,
        target,
        _t.velocity,
        tolerance: const Tolerance(distance: .001, velocity: .01),
      ),
    );
  }

  void _show(_Toast toast) {
    _timer?.cancel();
    setState(() {
      if (_t.value < .05) _epoch++;
      _toast = toast;
    });
    _drive(1, _enter);
    final hold = toast.rich ? 2400 : 1700;
    _timer = Timer(Duration(milliseconds: hold), () {
      if (mounted) _drive(0, _leave);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 24,
          right: 24,
          bottom: widget.bottom,
          child: IgnorePointer(
            child: Center(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _t,
                  builder: (context, child) {
                    final t = _t.value;
                    // 完全收起后整块不参与绘制，毛玻璃也不再采样背后。
                    return Visibility(
                      visible: t > .001,
                      maintainState: true,
                      child: Opacity(
                        // 透明度比位移先到位，收起时也先淡出，不会有半透明卡片拖在半空。
                        opacity: Curves.easeOut.transform(
                          (t * 1.5).clamp(0.0, 1.0),
                        ),
                        child: Transform.translate(
                          offset: Offset(0, (1 - t) * 26),
                          child: Transform.scale(
                            scale: (.9 + .1 * t).clamp(0.0, 1.015),
                            alignment: Alignment.bottomCenter,
                            child: child,
                          ),
                        ),
                      ),
                    );
                  },
                  child: Semantics(
                    key: ValueKey(_epoch),
                    liveRegion: true,
                    // Full-screen player routes can put the toast above the
                    // nearest Material. Use the app's system-font text theme.
                    child: DefaultTextStyle(
                      style: Theme.of(context).textTheme.bodyMedium!,
                      child: _toast.rich
                          ? _RichSurface(toast: _toast)
                          : _PlainToast(message: _toast.message),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PlainToast extends StatelessWidget {
  const _PlainToast({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.fg,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.emphasized,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Text(
              message,
              key: ValueKey(message),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: c.bg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 毛玻璃卡片只有一张：换提示时卡片原地改变宽度，里面的内容交叉过渡，
/// 不会出现两层模糊叠在一起。
class _RichSurface extends StatelessWidget {
  const _RichSurface({required this.toast});
  final _Toast toast;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: GlassSurface(
        radius: 22,
        color: c.surface.withValues(alpha: c.isDark ? .82 : .88),
        child: AnimatedSize(
          duration: Motion.of(context, Motion.slow),
          curve: Motion.emphasized,
          alignment: Alignment.centerLeft,
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [
                for (final p in previous) Positioned.fill(child: p),
                ?current,
              ],
            ),
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: child),
            child: _RichContent(key: ObjectKey(toast), toast: toast),
          ),
        ),
      ),
    );
  }
}

/// 内容依次入场：徽章弹出并轻转，标题与说明错开半拍上浮。
class _RichContent extends StatefulWidget {
  const _RichContent({super.key, required this.toast});
  final _Toast toast;

  @override
  State<_RichContent> createState() => _RichContentState();
}

class _RichContentState extends State<_RichContent>
    with TickerProviderStateMixin {
  static const _pop = SpringDescription(mass: 1, stiffness: 520, damping: 22);

  late final _badge = AnimationController.unbounded(vsync: this);
  late final _text = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context) || MotionPreference.calmOf(context)) {
      _badge.value = 1;
      _text.value = 1;
      return;
    }
    _badge.animateWith(SpringSimulation(_pop, 0, 1, 0));
    _text.forward();
  }

  @override
  void dispose() {
    _badge.dispose();
    _text.dispose();
    super.dispose();
  }

  Widget _rise(Widget child, double from, double to) {
    final a = CurvedAnimation(
      parent: _text,
      curve: Interval(from, to, curve: Curves.easeOutCubic),
    );
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .35),
          end: Offset.zero,
        ).animate(a),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final toast = widget.toast;
    final accent = toast.accent ?? c.fg;
    final detail = toast.detail;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _badge,
            builder: (context, child) {
              final t = _badge.value;
              return Transform.rotate(
                angle: (1 - t) * -.35,
                child: Transform.scale(scale: .55 + .45 * t, child: child),
              );
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: .45),
                    blurRadius: 12,
                    spreadRadius: -2,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Icon(
                toast.icon,
                size: 19,
                color: accent.computeLuminance() > .6
                    ? const Color(0xFF1C1C1E)
                    : const Color(0xFFFFFFFF),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _rise(
                  Text(
                    toast.message,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                      color: c.fg,
                    ),
                  ),
                  .1,
                  .75,
                ),
                if (detail != null)
                  _rise(
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        color: c.fg2,
                      ),
                    ),
                    .25,
                    1,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
