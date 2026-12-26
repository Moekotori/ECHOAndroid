import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'motion_transform.dart';

/// 按下缩小、松开带轻微回弹的点击区域。整个应用的点击反馈都走这里。
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = .96,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// 长按：列表行用它打开「更多」或进入多选。
  final VoidCallback? onLongPress;
  final double scale;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
    reverseDuration: const Duration(milliseconds: 460),
  );
  late final _scale = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
    reverseCurve: Motion.spring.flipped,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c
      ..duration = Motion.of(context, const Duration(milliseconds: 110))
      ..reverseDuration = Motion.of(context, const Duration(milliseconds: 460));
    _scale.reverseCurve = Motion.springOf(context).flipped;
    if (Motion.reduced(context)) _c.reset();
  }

  void _down() {
    if (_c.duration != Duration.zero) _c.forward();
  }

  void _up() {
    if (_c.value < .6 && _c.status == AnimationStatus.forward) {
      _c
          .animateTo(
            1,
            duration: Motion.of(context, const Duration(milliseconds: 70)),
          )
          .then<void>((_) {
            if (mounted) _c.reverse();
          });
    } else if (!_c.isDismissed) {
      _c.reverse();
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _down() : null,
        onTapUp: enabled ? (_) => _up() : null,
        onTapCancel: enabled ? _up : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: MotionTransform.scale(
          progress: _scale,
          map: (value) => 1 - (1 - widget.scale) * value,
          child: widget.child,
        ),
      ),
    );
  }
}
