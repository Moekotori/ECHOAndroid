import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 两栏并排，右栏拉到与左栏同高。
///
/// 左栏按自身内容排版，右栏得到与之相同的固定高度，适合列表旁放一张卡片。
/// 不依赖固有尺寸，左栏可以含 LayoutBuilder。
class MatchHeightRow extends MultiChildRenderObjectWidget {
  MatchHeightRow({
    super.key,
    required Widget lead,
    required Widget trail,
    this.leadFraction = .6,
    this.gap = 16,
  }) : super(children: [lead, trail]);

  /// 左栏占去掉间距后宽度的比例。
  final double leadFraction;
  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderMatchHeightRow(leadFraction: leadFraction, gap: gap);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderMatchHeightRow renderObject,
  ) {
    renderObject
      ..leadFraction = leadFraction
      ..gap = gap;
  }
}

class _Slot extends ContainerBoxParentData<RenderBox> {}

class RenderMatchHeightRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Slot>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Slot> {
  RenderMatchHeightRow({required double leadFraction, required double gap})
    : _leadFraction = leadFraction,
      _gap = gap;

  double _leadFraction;
  set leadFraction(double value) {
    if (value == _leadFraction) return;
    _leadFraction = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Slot) child.parentData = _Slot();
  }

  @override
  void performLayout() {
    final lead = firstChild!;
    final trail = childAfter(lead)!;
    final width = constraints.maxWidth;
    final usable = math.max(0.0, width - _gap);
    final leadWidth = usable * _leadFraction;
    lead.layout(
      BoxConstraints.tightFor(width: leadWidth),
      parentUsesSize: true,
    );
    final height = lead.size.height;
    trail.layout(
      BoxConstraints.tightFor(width: usable - leadWidth, height: height),
      parentUsesSize: true,
    );
    (lead.parentData! as _Slot).offset = Offset.zero;
    (trail.parentData! as _Slot).offset = Offset(leadWidth + _gap, 0);
    size = constraints.constrain(Size(width, height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
