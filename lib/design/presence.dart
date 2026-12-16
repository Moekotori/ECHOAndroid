import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// 一行内容的出现与离开：高度展开并淡入，离开时收起并淡出。
///
/// [visible] 变为 false 时收起，收完后调用 [onHidden]。需要「先收起再提交」
/// 的删除（例如列表项没有稳定 ID、提交后整表重建）在 [onHidden] 里提交。
class Presence extends StatefulWidget {
  const Presence({
    super.key,
    this.visible = true,
    this.appear = false,
    this.onHidden,
    required this.child,
  });

  final bool visible;

  /// 首次挂上时是否从收起状态展开。
  final bool appear;
  final VoidCallback? onHidden;
  final Widget child;

  @override
  State<Presence> createState() => _PresenceState();
}

class _PresenceState extends State<Presence>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    value: widget.visible && !widget.appear ? 1 : 0,
  )..addStatusListener(_status);
  late final _size = CurvedAnimation(
    parent: _c,
    curve: Motion.emphasized,
    reverseCurve: Motion.exit,
  );
  late final _fade = CurvedAnimation(
    parent: _c,
    curve: const Interval(.25, 1, curve: Curves.easeOut),
    reverseCurve: const Interval(.4, 1, curve: Curves.easeIn),
  );
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.visible && widget.appear) _run();
  }

  @override
  void didUpdateWidget(Presence old) {
    super.didUpdateWidget(old);
    if (old.visible != widget.visible) _run();
  }

  void _run() {
    _c.duration = Motion.of(context, Motion.medium);
    _c.reverseDuration = Motion.of(context, Motion.medium * .8);
    unawaited(widget.visible ? _c.forward() : _c.reverse());
  }

  void _status(AnimationStatus status) {
    if (status != AnimationStatus.dismissed || widget.visible) return;
    // 零时长时在构建中同步走到这里，推迟到构建之后再通知。
    scheduleMicrotask(() {
      if (mounted && !widget.visible) widget.onHidden?.call();
    });
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: !widget.visible,
    child: ExcludeSemantics(
      excluding: !widget.visible,
      child: SizeTransition(
        sizeFactor: _size,
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: _fade, child: widget.child),
      ),
    ),
  );
}

/// 竖排的一组行，按子项 key 比对前后两次：消失的行原位收起，新出现的行展开。
///
/// 每个子项都要有在本组内唯一的 key（如 `ValueKey(id)`）。首次构建不播入场。
class AnimatedRows extends StatefulWidget {
  const AnimatedRows({
    super.key,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<AnimatedRows> createState() => _AnimatedRowsState();
}

class _Row {
  _Row(this.child, {this.appear = false, this.leaving = false});
  final Widget child;
  final bool appear;
  final bool leaving;
  Key get key => child.key!;
}

class _AnimatedRowsState extends State<AnimatedRows> {
  late var _rows = [for (final child in widget.children) _Row(child)];

  @override
  void didUpdateWidget(AnimatedRows old) {
    super.didUpdateWidget(old);
    final next = widget.children;
    final at = {for (final (i, c) in next.indexed) c.key!: i};
    final shown = {
      for (final row in _rows)
        if (!row.leaving) row.key,
    };
    final merged = <_Row>[];
    var emitted = 0;
    void emitThrough(int end) {
      for (; emitted <= end; emitted++) {
        final child = next[emitted];
        merged.add(_Row(child, appear: !shown.contains(child.key)));
      }
    }

    // 保持离开中的行在原来的相对位置，其余按新顺序排。
    for (final row in _rows) {
      final index = at[row.key];
      if (index == null) {
        merged.add(row.leaving ? row : _Row(row.child, leaving: true));
      } else if (index >= emitted) {
        emitThrough(index);
      }
    }
    emitThrough(next.length - 1);
    _rows = merged;
  }

  void _gone(Key key) => setState(
    () => _rows = [
      for (final row in _rows)
        if (!(row.leaving && row.key == key)) row,
    ],
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: widget.crossAxisAlignment,
    children: [
      for (final row in _rows)
        Presence(
          key: row.key,
          appear: row.appear,
          visible: !row.leaving,
          onHidden: () => _gone(row.key),
          child: row.child,
        ),
    ],
  );
}

/// 固定行高的长列表（`SliverVariedExtentList`）里一次收起一行：先收起，
/// 收完再提交；提交成功后保持收起，等列表换成新数据时调用 [settle] 复位，
/// 提交失败就展开回来。行高按 [extentOf] 给，行内容用 [wrap] 包一层。
///
/// 不换成可变高度列表，是为了保留按行号跳转、恢复位置这些依赖固定行高的算法。
class FixedRowLeave extends ChangeNotifier {
  FixedRowLeave({required TickerProvider vsync})
    : _c = AnimationController(vsync: vsync, value: 1) {
    _c.addListener(notifyListeners);
  }

  final AnimationController _c;
  late final _curve = CurvedAnimation(
    parent: _c,
    curve: Motion.emphasized,
    reverseCurve: Motion.exit,
  );
  late final _fade = CurvedAnimation(
    parent: _c,
    curve: const Interval(.25, 1, curve: Curves.easeOut),
    reverseCurve: const Interval(.4, 1, curve: Curves.easeIn),
  );
  Object? _key;
  var _committed = false;

  /// 正在收起或等待刷新的那一行；为空时列表照常。
  Object? get key => _key;

  /// 收起这一行并提交 [commit]。已有一行在收起时忽略。
  Future<void> remove(
    BuildContext context,
    Object key,
    Future<bool> Function() commit,
  ) async {
    if (_key != null) return;
    _key = key;
    _committed = false;
    _c
      ..duration = Motion.of(context, Motion.medium)
      ..reverseDuration = Motion.of(context, Motion.medium * .8);
    notifyListeners();
    try {
      await _c.reverse().orCancel;
    } on TickerCanceled {
      return;
    }
    final ok = await commit();
    if (_key != key) return;
    if (ok) {
      _committed = true;
      return;
    }
    try {
      await _c.forward().orCancel;
    } on TickerCanceled {
      return;
    }
    _reset();
  }

  /// 列表换成新数据后调用：已提交的那一行复位，新数据里它已不在。
  void settle() {
    if (_committed) _reset();
  }

  void _reset() {
    _key = null;
    _committed = false;
    _c.value = 1;
    notifyListeners();
  }

  double extentOf(Object rowKey, double extent) =>
      rowKey == _key ? extent * _curve.value : extent;

  Widget wrap(Object rowKey, double extent, Widget child) {
    if (rowKey != _key) return child;
    return IgnorePointer(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topCenter,
          minHeight: extent,
          maxHeight: extent,
          child: FadeTransition(opacity: _fade, child: child),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _curve.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }
}
