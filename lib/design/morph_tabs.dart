import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';

/// 顶部文字标签。各项同字号、按文字基线对齐；选中项字重、颜色连续过渡，
/// 下划线跟随滑动，移动途中拉长。
class MorphTabs extends StatefulWidget {
  const MorphTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.gap = 24,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final double gap;

  @override
  State<MorphTabs> createState() => _MorphTabsState();
}

class _MorphTabsState extends State<MorphTabs>
    with SingleTickerProviderStateMixin {
  late final _t = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  // 标签放不下时横向滑动：选中项滚进视野，被截断的一侧淡出。
  final _scroll = ScrollController();
  final _keys = <GlobalKey>[];
  bool _fadeStart = false, _fadeEnd = false;
  bool _pendingReveal = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
  }

  void _reveal({bool jump = false}) {
    if (!mounted || widget.index >= _keys.length) return;
    final tab = _keys[widget.index].currentContext;
    if (tab == null || !_scroll.hasClients) return;
    if (!_scroll.position.hasContentDimensions) return;
    _pendingReveal = false;
    if (_scroll.position.maxScrollExtent <= 0) return;
    final render = tab.findRenderObject();
    if (render == null || !render.attached) return;
    _scroll.position.ensureVisible(
      render,
      alignment: .5,
      duration: jump ? Duration.zero : Motion.of(context, Motion.medium),
      curve: Motion.emphasized,
    );
  }

  bool _onMetrics(ScrollMetrics m) {
    if (_pendingReveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
    }
    final start = m.pixels > .5;
    final end = m.pixels < m.maxScrollExtent - .5;
    if (start != _fadeStart || end != _fadeEnd) {
      setState(() {
        _fadeStart = start;
        _fadeEnd = end;
      });
    }
    return false;
  }

  static const _inactive = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w500,
    height: 1.2,
  );
  static const _active = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  @override
  void didUpdateWidget(MorphTabs old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      _pendingReveal = true;
      _t.animateTo(
        widget.index.toDouble(),
        duration: Motion.of(context, const Duration(milliseconds: 420)),
        curve: Motion.emphasized,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final inactive = _inactive.copyWith(color: c.fg3);
    final active = _active.copyWith(color: c.fg);
    final n = widget.labels.length;
    while (_keys.length < n) {
      _keys.add(GlobalKey());
    }

    // ShaderMask 一直在树里，只换渐变两端的透明度，避免重建滚动视图丢掉位置。
    const solid = Color(0xFF000000), clear = Color(0x00000000);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (e) => e.depth == 0 && _onMetrics(e.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (e) => e.depth == 0 && _onMetrics(e.metrics),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) {
            final f = (20 / math.max(rect.width, 1)).clamp(0.0, .5);
            return LinearGradient(
              colors: [
                _fadeStart ? clear : solid,
                solid,
                solid,
                _fadeEnd ? clear : solid,
              ],
              stops: [0, f, 1 - f, 1],
            ).createShader(rect);
          },
          // 鼠标、触控板也能按住拖动，不只手指。
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: _strip(c, inactive, active, n),
            ),
          ),
        ),
      ),
    );
  }

  Widget _strip(EchoColors c, TextStyle inactive, TextStyle active, int n) =>
      AnimatedBuilder(
        animation: _t,
        builder: (context, _) {
          final t = _t.value.clamp(0.0, n - 1.0);
          return _TabStrip(
            t: t,
            height: 44,
            children: [
              for (var i = 0; i < n; i++)
                Semantics(
                  key: _keys[i],
                  selected: i == widget.index,
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onChanged(i),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        widget.gap / 2,
                        8,
                        widget.gap / 2,
                        9,
                      ),
                      child: Text(
                        widget.labels[i],
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle.lerp(
                          inactive,
                          active,
                          Curves.easeOut.transform(
                            (1 - (t - i).abs()).clamp(0.0, 1.0),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.fg,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          );
        },
      );
}

/// 横排标签并在下方放下划线。标签宽度在布局阶段读取，字体晚加载时也会重新对齐。
/// 最后一个子节点是下划线。
class _TabStrip extends MultiChildRenderObjectWidget {
  const _TabStrip({
    required this.t,
    required this.height,
    required super.children,
  });
  final double t, height;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTabStrip(t, height);

  @override
  void updateRenderObject(BuildContext context, _RenderTabStrip r) => r
    ..t = t
    ..height = height;
}

class _StripData extends ContainerBoxParentData<RenderBox> {}

class _RenderTabStrip extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _StripData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _StripData> {
  _RenderTabStrip(this._t, this._height);

  double _t, _height;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsLayout();
  }

  set height(double v) {
    if (v == _height) return;
    _height = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StripData) child.parentData = _StripData();
  }

  @override
  void performLayout() {
    final kids = <RenderBox>[];
    for (var c = firstChild; c != null; c = childAfter(c)) {
      kids.add(c);
    }
    final bar = kids.removeLast();
    final centers = <double>[];
    // 中文和拉丁字母的字形高度不同，按基线对齐，避免两个标签一高一低。
    var below = 0.0;
    for (final k in kids) {
      k.layout(BoxConstraints(maxHeight: _height), parentUsesSize: true);
      final base =
          k.getDistanceToBaseline(TextBaseline.alphabetic) ?? k.size.height;
      below = math.max(below, k.size.height - base);
    }
    var x = 0.0;
    for (final k in kids) {
      final base =
          k.getDistanceToBaseline(TextBaseline.alphabetic) ?? k.size.height;
      (k.parentData! as _StripData).offset = Offset(x, _height - below - base);
      centers.add(x + k.size.width / 2);
      x += k.size.width;
    }
    final n = kids.length;
    final t = _t.clamp(0.0, n - 1.0);
    final i0 = t.floor().clamp(0, n - 1);
    final i1 = math.min(i0 + 1, n - 1);
    final frac = t - i0;
    final cx = centers[i0] + (centers[i1] - centers[i0]) * frac;
    final w = 16 + math.sin(math.pi * frac) * 20;
    bar.layout(BoxConstraints.tight(Size(w, 3)));
    (bar.parentData! as _StripData).offset = Offset(cx - w / 2, _height - 3);
    size = constraints.constrain(Size(x, _height));
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
