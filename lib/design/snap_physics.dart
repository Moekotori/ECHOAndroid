import 'package:material_ui/material_ui.dart';

/// 横向卡片架的吸附滚动：按卡片宽度对齐，惯性方向决定落点。
class SnapScrollPhysics extends ScrollPhysics {
  const SnapScrollPhysics({required this.extent, super.parent});
  final double extent;

  @override
  SnapScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      SnapScrollPhysics(extent: extent, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tol = toleranceFor(position);
    final projected = position.pixels + velocity * .22;
    final target = ((projected / extent).round() * extent).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < tol.distance &&
        velocity.abs() < tol.velocity) {
      return null;
    }
    return ScrollSpringSimulation(
      const SpringDescription(mass: 1, stiffness: 180, damping: 26),
      position.pixels,
      target,
      velocity,
      tolerance: tol,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}
