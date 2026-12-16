import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// 弹层里的列表滚到顶后继续往下拉，整个弹层跟手下移；松手拉得够远或甩得够快就关闭，
/// 否则弹回。往回推时先把弹层推回原位，再让列表滚动。
///
/// 系统弹层只在列表以外的地方接拖动，这里补上列表区域。滚轮选择器（时间弹层）不参与。
class SheetPullDown extends StatefulWidget {
  const SheetPullDown({super.key, required this.child});
  final Widget child;

  @override
  State<SheetPullDown> createState() => _SheetPullDownState();
}

class _SheetPullDownState extends State<SheetPullDown>
    with SingleTickerProviderStateMixin
    implements PullTarget {
  static const _closeDistance = 96.0, _closeVelocity = 800.0;

  double _pull = 0;
  bool _closing = false;
  late final AnimationController _back = AnimationController.unbounded(
    vsync: this,
  )..addListener(() => setState(() => _pull = math.max(0, _back.value)));

  /// 同一个实例贯穿始终：换实例会让列表重建滚动位置，打断正在进行的拖动。
  late final _physics = PullHandoffPhysics(
    this,
    parent: const ClampingScrollPhysics(),
  );

  @override
  bool get pulling => _pull > 0 && !_closing;

  @override
  double pullBy(double offset) {
    _back.stop();
    final next = _pull + offset;
    setState(() => _pull = math.max(0, next));
    return math.min(0, next);
  }

  @override
  Future<void> releasePull(double velocity) async {
    if (_pull >= _closeDistance || velocity >= _closeVelocity) {
      _closing = true;
      // 保留当前下移量，弹层从手指位置接着滑出。
      if (await Navigator.of(context).maybePop()) return;
      _closing = false;
    }
    if (!mounted) return;
    _back.value = _pull;
    await _back.animateTo(
      0,
      duration: Motion.of(context, const Duration(milliseconds: 380)),
      curve: Motion.springOf(context),
    );
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: Offset(0, _pull),
    child: ScrollConfiguration(
      // 弹层自己会动，列表顶端不再叠拉伸效果。
      behavior: ScrollConfiguration.of(
        context,
      ).copyWith(physics: _physics, overscroll: false),
      child: widget.child,
    ),
  );
}

/// 列表滚到顶后继续下拉时接手的外层（弹层、播放页）。
abstract interface class PullTarget {
  bool get mounted;

  /// 外层已经被拉下来、还没在关闭。
  bool get pulling;

  /// 手指位移交给外层，返回外层没吃掉、该由列表滚动的部分（向下为正）。
  double pullBy(double offset);

  /// 松手或拖动被打断：[velocity] 为手指向下的速度，打断时为 0。
  void releasePull(double velocity);
}

/// 给竖向列表用的滚动规则：到顶后继续往下拉交给 [target]，往回推时先还原外层再滚列表。
/// 横向列表和滚轮选择器不参与。
class PullHandoffPhysics extends ScrollPhysics {
  const PullHandoffPhysics(this.target, {super.parent});
  final PullTarget target;

  @override
  PullHandoffPhysics applyTo(ScrollPhysics? ancestor) =>
      PullHandoffPhysics(target, parent: buildParent(ancestor));

  bool _handles(ScrollMetrics p) =>
      p.axis == Axis.vertical && p is! FixedExtentMetrics && target.mounted;

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (_handles(position) &&
        (target.pulling ||
            (offset > 0 && position.pixels <= position.minScrollExtent))) {
      return super.applyPhysicsToUserOffset(position, target.pullBy(offset));
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (_handles(position) && target.pulling) {
      // 滚动速度向上为正，手指向下甩是负值。
      target.releasePull(-velocity);
      return null;
    }
    return super.createBallisticSimulation(position, velocity);
  }
}
