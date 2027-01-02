import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'queue_motion.dart';
import 'queue_row.dart';

/// The current row may have an extra label. All other resting rows have the
/// same height. Keep variable layout for the label and swipe animations, but
/// never build the intervening rows to open or jump deep in a long queue.
class QueueScrollList extends StatelessWidget {
  const QueueScrollList({
    super.key,
    required this.scrollController,
    required this.itemCount,
    required this.itemBuilder,
    required this.onReorderItem,
    required this.labelIndex,
  });

  final ScrollController? scrollController;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ReorderCallback onReorderItem;
  final int? labelIndex;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: scrollController,
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 24),
        sliver: _QueueReorderable(
          labelIndex: labelIndex,
          itemCount: itemCount,
          itemBuilder: itemBuilder,
          onReorderItem: onReorderItem,
        ),
      ),
    ],
  );
}

class _QueueReorderable extends SliverReorderableList {
  const _QueueReorderable({
    required this.labelIndex,
    required super.itemBuilder,
    required super.itemCount,
    required super.onReorderItem,
  }) : super(proxyDecorator: _dragged);

  final int? labelIndex;

  static Widget _dragged(
    Widget child,
    int index,
    Animation<double> animation,
  ) => AnimatedBuilder(
    animation: animation,
    builder: (_, row) => Material(
      elevation: 6 * Curves.easeInOut.transform(animation.value),
      child: row,
    ),
    child: child,
  );

  @override
  SliverReorderableListState createState() => _QueueReorderableState();
}

class _QueueReorderableState extends SliverReorderableListState {
  @override
  Widget build(BuildContext context) {
    // Retain Flutter's drag, keep-alive and accessibility wrappers. If the
    // framework changes the sliver type, fall back to its normal layout.
    final list = super.build(context);
    if (list is! SliverList) return list;
    return _QueueRows(
      delegate: list.delegate,
      labelIndex: (widget as _QueueReorderable).labelIndex,
    );
  }
}

class _QueueRows extends SliverList {
  const _QueueRows({required super.delegate, required this.labelIndex});
  final int? labelIndex;

  @override
  _RenderQueueRows createRenderObject(BuildContext context) => _RenderQueueRows(
    childManager: context as SliverMultiBoxAdaptorElement,
    labelIndex: labelIndex,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderQueueRows renderObject) {
    renderObject.labelIndex = labelIndex;
  }

  @override
  double estimateMaxScrollOffset(
    SliverConstraints? constraints,
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => math.max(
    trailingScrollOffset,
    delegate.estimatedChildCount! * QueueRow.height +
        (labelIndex == null ? 0 : QueueNextLabel.height),
  );
}

class _RenderQueueRows extends RenderSliverList {
  _RenderQueueRows({required super.childManager, required int? labelIndex})
    : _labelIndex = labelIndex;

  int? _labelIndex;
  set labelIndex(int? value) {
    if (_labelIndex == value) return;
    // The old label can disappear outside the laid-out range, e.g. when
    // entering search. Correct the anchor even if that row is not mounted.
    final first = firstChild;
    if (first != null) {
      final index = indexOf(first);
      final before = _labelIndex != null && _labelIndex! < index;
      final after = value != null && value < index;
      if (before != after) {
        final data = first.parentData! as SliverMultiBoxAdaptorParentData;
        data.layoutOffset =
            index * QueueRow.height + (after ? QueueNextLabel.height : 0);
      }
    }
    _labelIndex = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final count = childManager.estimatedChildCount ?? 0;
    if (count > 0) {
      final top = constraints.scrollOffset + constraints.cacheOrigin;
      // Start at most one row early, including when the top cuts the label.
      final start = ((top - QueueNextLabel.height) / QueueRow.height)
          .floor()
          .clamp(0, count - 1);
      final first = firstChild;
      final last = lastChild;
      if (first != null &&
          last != null &&
          (start > indexOf(last) + 2 ||
              top + constraints.remainingCacheExtent <
                  indexOf(first) * QueueRow.height)) {
        collectGarbage(childCount, 0);
      }
      if (firstChild == null && start > 0) {
        final extra = _labelIndex != null && _labelIndex! < start
            ? QueueNextLabel.height
            : 0.0;
        addInitialChild(
          index: start,
          layoutOffset: start * QueueRow.height + extra,
        );
      }
    }
    super.performLayout();
  }
}
