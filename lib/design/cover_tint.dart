import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// 当前封面色相。换歌时沿色环最短路径平滑过渡，依赖它的控件逐帧跟随。
class CoverTint extends InheritedWidget {
  const CoverTint({super.key, required this.hue, required super.child});
  final double hue;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CoverTint>()?.hue ?? 232;

  @override
  bool updateShouldNotify(CoverTint old) => old.hue != hue;
}

class AnimatedCoverTint extends StatefulWidget {
  const AnimatedCoverTint({super.key, required this.hue, required this.child});
  final double hue;
  final Widget child;

  @override
  State<AnimatedCoverTint> createState() => _AnimatedCoverTintState();
}

class _AnimatedCoverTintState extends State<AnimatedCoverTint>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Motion.tint);
  late final _curve = CurvedAnimation(parent: _c, curve: Curves.easeInOutCubic);
  late double _from = widget.hue, _to = widget.hue;

  double get _value => (_from + (_to - _from) * _curve.value) % 360;

  @override
  void didUpdateWidget(AnimatedCoverTint old) {
    super.didUpdateWidget(old);
    if (old.hue == widget.hue) return;
    final current = _value;
    final diff = ((widget.hue - current + 540) % 360) - 180;
    _from = current;
    _to = current + diff;
    _c
      ..duration = Motion.of(context, Motion.tint)
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) => CoverTint(hue: _value, child: child!),
    child: widget.child,
  );
}
