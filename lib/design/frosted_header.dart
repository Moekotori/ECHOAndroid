import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';

/// 固定在顶部的页头。停在顶部时完全透明，让封面光晕连续穿过；
/// 内容滚到下面后按滚动距离渐显毛玻璃与分隔线。
///
/// [grow] 给页头加一段随动画伸缩的高度（例如页内搜索行），在布局时读取，
/// 不必每帧重建页头；伸缩的那一行自己按同一个动画改变高度来触发重排。
class FrostedHeaderDelegate extends SliverPersistentHeaderDelegate {
  FrostedHeaderDelegate({
    required this.extent,
    required this.frost,
    required this.child,
    this.grow,
    this.growExtent = 0,
  });

  final double extent;
  final ValueListenable<double> frost;
  final Widget child;
  final Animation<double>? grow;
  final double growExtent;

  double get _extent =>
      extent + growExtent * (grow?.value ?? 0).clamp(0.0, 1.0);

  @override
  double get minExtent => _extent;
  @override
  double get maxExtent => _extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      FrostedBar(frost: frost, child: child);

  @override
  bool shouldRebuild(FrostedHeaderDelegate old) =>
      old.extent != extent ||
      old.child != child ||
      old.frost != frost ||
      old.grow != grow ||
      old.growExtent != growExtent;
}

class FrostedBar extends StatelessWidget {
  const FrostedBar({super.key, required this.frost, required this.child});
  final ValueListenable<double> frost;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ValueListenableBuilder<double>(
      valueListenable: frost,
      child: child,
      builder: (context, v, child) => ClipRect(
        child: BackdropFilter(
          enabled: v > .01,
          filter: ui.ImageFilter.blur(sigmaX: 20 * v, sigmaY: 20 * v),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: c.bg.withValues(alpha: .78 * v),
              border: Border(
                bottom: BorderSide(
                  color: c.line.withValues(alpha: c.line.a * v),
                ),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 根据滚动位置算页头毛玻璃强度（0~1）。
class FrostController extends ValueNotifier<double> {
  FrostController() : super(0);
  void update(double offset) => value = (offset / 28).clamp(0.0, 1.0);
}
