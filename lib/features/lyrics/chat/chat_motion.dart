import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';

/// 新消息入场：高度从零长出来，把上面的消息平滑推上去；同时从左下角轻弹出来、淡入。
///
/// [animate] 为假时直接显示，用于打开页面时已有的消息。
class ChatArrive extends StatefulWidget {
  const ChatArrive({super.key, required this.animate, required this.child});
  final bool animate;
  final Widget child;

  @override
  State<ChatArrive> createState() => _ChatArriveState();
}

class _ChatArriveState extends State<ChatArrive>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
    value: widget.animate ? 0 : 1,
  );
  late final _size = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  late final _fade = CurvedAnimation(
    parent: _c,
    curve: const Interval(.1, .6, curve: Curves.easeOut),
  );
  late final _scale = Tween(
    begin: .78,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _c, curve: const Cubic(.3, 1.35, .5, 1)));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.animate || _c.isAnimating || _c.value > 0) return;
    final duration = Motion.of(context, const Duration(milliseconds: 560));
    if (duration == Duration.zero) {
      _c.value = 1;
    } else {
      _c.duration = duration;
      _c.forward();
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
  Widget build(BuildContext context) => FadeTransition(
    opacity: _fade,
    child: ScaleTransition(
      alignment: Alignment.bottomLeft,
      scale: _scale,
      // 不用 SizeTransition：它的裁剪会把气泡投影切成直边。新消息在列表最底，
      // 长高时超出的部分落在视口外。
      child: AnimatedBuilder(
        animation: _size,
        builder: (_, child) => Align(
          alignment: Alignment.topLeft,
          heightFactor: _size.value,
          child: child,
        ),
        child: widget.child,
      ),
    ),
  );
}

/// [show] 变真时从左上角展开：宽高一起从零长到全尺寸，同时淡入。
/// 用于唱完一句后补上的翻译，气泡跟着平滑变大。
class ChatReveal extends StatefulWidget {
  const ChatReveal({super.key, required this.show, required this.child});
  final bool show;
  final Widget child;

  @override
  State<ChatReveal> createState() => _ChatRevealState();
}

class _ChatRevealState extends State<ChatReveal>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.show ? 1 : 0,
  );

  @override
  void didUpdateWidget(ChatReveal old) {
    super.didUpdateWidget(old);
    if (old.show == widget.show) return;
    _c.duration = Motion.of(context, const Duration(milliseconds: 420));
    widget.show ? _c.forward() : _c.reverse();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, child) {
      final t = Curves.easeOutCubic.transform(_c.value);
      if (t == 0) return const SizedBox.shrink();
      return ClipRect(
        child: Align(
          alignment: Alignment.topLeft,
          widthFactor: t,
          heightFactor: t,
          child: Opacity(opacity: t, child: child),
        ),
      );
    },
    child: widget.child,
  );
}
