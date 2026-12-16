import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'sheet_frame.dart';

/// 换排序或筛选时的重排动画，列表、网格通用。项用 [SortSlot] 包一层并给出
/// 稳定的 id，列表里再放一层 [SortGhosts]。
///
/// - 仍在屏幕上的项从旧位置滑到新位置，走得远的半途略微变淡，交错时不打架；
/// - 离开的项按换序前的样子原地淡出（[SortGhosts] 画它们的快照），不会一下
///   清空；
/// - 新出现的项自上而下依次淡入。
///
/// 改顺序前调用 [capture] 记下各项并开播，随后照常 setState。位移只挪图层，
/// 不重新布局、不重画行内容；懒加载列表复用行时按 id 重新对位。
class SortMotion {
  SortMotion({required TickerProvider vsync})
    : _controller = AnimationController(vsync: vsync, value: 1) {
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _forget();
    });
  }

  final AnimationController _controller;
  final _slots = <_RenderSortSlot>{};
  Map<Object, _Snapshot> _before = const {};
  int _generation = 0;
  double _viewHeight = 800;

  /// 本轮滑动的项：起止的屏幕矩形，供新项避开它们的路径。
  final _movers = <(Rect, Rect)>[];

  /// 滑动在前八成时间里走完，收尾不拖到和进场的项叠在一起。
  static double _glideAt(double u) =>
      const Interval(0, .8, curve: Motion.emphasized).transform(u);

  /// 新项在 [area] 淡入前要等的时刻：路过这里的滑动项大半离开之后。
  /// 沿时间轴取样，网格里斜着走的项也算得对。
  double _clearAt(Rect area) {
    var last = -1.0;
    for (final (from, to) in _movers) {
      final path = from.expandToInclude(to);
      if (!path.overlaps(area)) continue;
      for (var step = 0; step <= 30; step++) {
        final u = step / 30;
        final at = Rect.lerp(from, to, _glideAt(u))!;
        final cross = at.intersect(area);
        if (cross.width > 0 &&
            cross.height > .35 * math.min(at.height, area.height) &&
            u > last) {
          last = u;
        }
      }
    }
    return last + 1 / 30;
  }

  /// 列表内容区的上沿（屏幕坐标），即固定页头的下沿，由 [SortGhosts] 每帧
  /// 记下。页头底下露不出来的部分不当作「看得见」。
  double _contentTop = double.negativeInfinity;

  Listenable get _ticks => _controller;
  double get _u => _controller.value;
  bool get _running => _controller.isAnimating;

  /// 记下当前各项，并从下一帧起播放重排。关闭动画时什么也不做。
  void capture(BuildContext context) {
    remember(context);
    play(context);
  }

  /// 只记下各项。新顺序要等异步读取时用它，结果到了再调 [play]，
  /// 读取失败调 [forget]。
  void remember(BuildContext context) {
    _forget();
    if (Motion.reduced(context)) return;
    final view = MediaQuery.sizeOf(context);
    final screen = Offset.zero & view;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    _viewHeight = view.height;
    final visible = Rect.fromLTRB(
      screen.left,
      _contentTop.clamp(screen.top, screen.bottom),
      screen.right,
      screen.bottom,
    );
    _before = {
      for (final slot in _slots)
        if (slot.attached && slot.hasSize)
          slot.id: ?slot._snapshot(visible, ratio),
    };
  }

  /// 在换上新顺序的同一帧调用：各项从 [remember] 记下的位置出发。
  void play(BuildContext context) {
    if (_before.isEmpty || Motion.reduced(context)) {
      _forget();
      return;
    }
    _generation++;
    _movers.clear();
    _controller
      ..duration = Motion.of(context, const Duration(milliseconds: 560))
      ..forward(from: 0);
  }

  void forget() => _forget();

  /// 从弹层里应用排序时，等弹层大半收起再换顺序，重排整段露在外面；
  /// 剩下的收尾和重排开头叠在一起，不显得拖沓。
  static Future<void> afterSheet(BuildContext context) => Future.delayed(
    (sheetMotion(context).reverseDuration ?? Duration.zero) * .6,
  );

  void _forget() {
    for (final shot in _before.values) {
      shot.image?.dispose();
    }
    _before = const {};
  }

  void dispose() {
    _forget();
    _controller.dispose();
  }

  /// 离开的项：在旧位置淡出并轻轻上浮。[origin] 是画布原点的屏幕坐标。
  void _paintGhosts(Canvas canvas, Offset offset, Offset origin) {
    if (!_running || _before.isEmpty) return;
    final fade = const Interval(0, .3, curve: Curves.easeOut).transform(_u);
    if (fade >= 1) return;
    canvas.save();
    // 页头之下才画：回到顶部后页头变透明，压在它底下的旧行不能露出来。
    canvas.clipRect(
      Rect.fromLTRB(-1e5, offset.dy + _contentTop - origin.dy, 1e5, 1e5),
    );
    final live = {
      for (final slot in _slots)
        if (slot.attached) slot.id,
    };
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, 1 - fade);
    for (final MapEntry(key: id, value: shot) in _before.entries) {
      final image = shot.image;
      if (image == null || live.contains(id)) continue;
      final at = offset + shot.origin - origin + Offset(0, -6 * fade);
      canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        at & shot.size,
        paint,
      );
    }
    canvas.restore();
  }
}

/// 换序前一项的样子：屏幕位置、大小，在屏幕内时还有一张快照供淡出。
class _Snapshot {
  const _Snapshot(this.origin, this.size, this.image);
  final Offset origin;
  final Size size;
  final ui.Image? image;
}

class SortSlot extends StatelessWidget {
  const SortSlot({
    super.key,
    required this.motion,
    required this.id,
    required this.child,
  });

  final SortMotion motion;

  /// 跨排序不变的身份，例如曲目、专辑或歌单本身。
  final Object id;
  final Widget child;

  // 内容单独成层：滑动时只挪图层，离开前可直接取快照。
  @override
  Widget build(BuildContext context) => _SortSlotBox(
    motion: motion,
    id: id,
    child: RepaintBoundary(child: child),
  );
}

class _SortSlotBox extends SingleChildRenderObjectWidget {
  const _SortSlotBox({
    required this.motion,
    required this.id,
    required super.child,
  });

  final SortMotion motion;
  final Object id;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSortSlot(motion, id);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderSortSlot)
      ..motion = motion
      ..id = id;
  }
}

class _RenderSortSlot extends RenderProxyBox {
  _RenderSortSlot(this._motion, this._id);

  SortMotion _motion;
  set motion(SortMotion value) {
    if (identical(value, _motion)) return;
    if (attached) _leave();
    _motion = value;
    if (attached) _join();
    _seen = -1;
  }

  Object _id;
  Object get id => _id;
  set id(Object value) {
    if (value == _id) return;
    _id = value;
    // 懒加载列表按位置复用行：换了内容就重新对位，不沿用上一项的位移。
    _seen = -1;
    markNeedsPaint();
  }

  /// 本轮重排里起点相对终点的位移；为 null 时是新出现的项，
  /// [_enter] 是它按所在高度错开的淡入起点，到点时再按路过的滑动项推迟一次
  /// （[_settled]）。
  int _seen = -1;
  Offset? _delta;
  double _enter = 0;
  bool _settled = false;
  Rect _area = Rect.zero;

  void _join() {
    _motion._slots.add(this);
    _motion._ticks.addListener(markNeedsPaint);
  }

  void _leave() {
    _motion._slots.remove(this);
    _motion._ticks.removeListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _join();
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  bool get _active => _motion._running && _seen == _motion._generation;

  double get _glide => SortMotion._glideAt(_motion._u);

  Offset _shift() {
    final delta = _delta;
    if (!_active || delta == null) return Offset.zero;
    return delta * (1 - _glide);
  }

  /// [visible] 是页头以下的屏幕区域。中线被页头盖住的项不记：它在新顺序里
  /// 当作新出现的项淡入，而不是从页头底下钻出来。
  _Snapshot? _snapshot(Rect visible, double ratio) {
    final origin = localToGlobal(Offset.zero) + _shift();
    if (origin.dy + size.height / 2 < visible.top) return null;
    final onScreen = visible.overlaps(origin & size);
    return _Snapshot(origin, size, onScreen ? _image(ratio) : null);
  }

  ui.Image? _image(double ratio) {
    final boundary = child;
    if (boundary is! RenderRepaintBoundary || boundary.layer == null) {
      return null;
    }
    var dirty = false;
    assert(() {
      dirty = boundary.debugNeedsPaint;
      return true;
    }());
    if (dirty) return null;
    return boundary.toImageSync(pixelRatio: ratio);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    if (!_motion._running) {
      context.paintChild(child, offset);
      return;
    }
    if (_seen != _motion._generation) {
      _seen = _motion._generation;
      final now = localToGlobal(Offset.zero);
      final from = _motion._before[_id]?.origin;
      // 半截压在页头下的项从页头下沿出发，不从透明页头里穿出来。
      _delta = from == null
          ? null
          : Offset(from.dx, math.max(from.dy, _motion._contentTop)) - now;
      _area = now & size;
      if (_delta case final delta?) {
        _motion._movers.add((_area.shift(delta), _area));
      }
      // 等离开的项大半淡出再进场，越靠下越晚，形成自上而下的一道。
      final depth = (now.dy / _motion._viewHeight).clamp(0.0, 1.0);
      _enter = .18 + .18 * depth;
      _settled = false;
    }
    final u = _motion._u;
    final delta = _delta;
    if (delta != null) {
      final at = offset + delta * (1 - _glide);
      // 走得越远，半途越淡，和别的行交错时不显得乱。
      final reach = (delta.distance / 240).clamp(0.0, 1.0);
      final alpha = 1 - .32 * reach * math.sin(math.pi * _glide);
      if (alpha >= .995) {
        context.paintChild(child, at);
      } else {
        context.pushOpacity(
          at,
          (alpha * 255).round(),
          (context, offset) => context.paintChild(child, offset),
        );
      }
      return;
    }
    // 到点时各滑动项都已画过一帧、登记了路径：挡在路上就再等它过去，
    // 最晚也留出完整的淡入时间。
    if (!_settled && u >= _enter) {
      _settled = true;
      _enter = math.max(_enter, math.min(_motion._clearAt(_area), .54));
    }
    final appear = (u - _enter) / .46;
    if (appear <= 0) return;
    if (appear >= 1) {
      context.paintChild(child, offset);
      return;
    }
    final fade = Curves.easeOut.transform(appear);
    final rise = 14 * (1 - Motion.emphasized.transform(appear));
    context.pushOpacity(
      offset,
      (fade * 255).round(),
      (context, offset) => context.paintChild(child, offset + Offset(0, rise)),
    );
  }
}

/// 画离开项的淡出快照。放在列表所在的滚动视图里、页头之后，
/// 这样快照被页头盖住、被视口裁切，和行本身一致；本身不占位置。
class SortGhosts extends LeafRenderObjectWidget {
  const SortGhosts({super.key, required this.motion}) : _sliver = false;

  /// 放进 CustomScrollView 的 slivers，紧跟在页头后面。
  const SortGhosts.sliver({super.key, required this.motion}) : _sliver = true;

  final SortMotion motion;
  final bool _sliver;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _sliver ? _RenderGhostSliver(motion) : _RenderGhostBox(motion);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _GhostPainter).motion = motion;
  }
}

mixin _GhostPainter on RenderObject {
  late SortMotion _motion;
  set motion(SortMotion value) {
    if (identical(value, _motion)) return;
    if (attached) _motion._ticks.removeListener(markNeedsPaint);
    _motion = value;
    if (attached) _motion._ticks.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion._ticks.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _motion._ticks.removeListener(markNeedsPaint);
    super.detach();
  }

  /// 本层原点到内容区上沿的距离：盒子是 0，跟在固定页头后的 sliver 是页头
  /// 盖住的那一截。
  double get _topInset;

  void _paintGhosts(PaintingContext context, Offset offset) {
    final origin = MatrixUtils.transformPoint(
      getTransformTo(null),
      Offset.zero,
    );
    _motion._contentTop = origin.dy + _topInset;
    if (!_motion._running) return;
    _motion._paintGhosts(context.canvas, offset, origin);
  }
}

class _RenderGhostBox extends RenderBox with _GhostPainter {
  _RenderGhostBox(SortMotion motion) {
    _motion = motion;
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  double get _topInset => 0;

  @override
  void paint(PaintingContext context, Offset offset) =>
      _paintGhosts(context, offset);
}

class _RenderGhostSliver extends RenderSliver with _GhostPainter {
  _RenderGhostSliver(SortMotion motion) {
    _motion = motion;
  }

  @override
  double get _topInset => constraints.overlap;

  @override
  void performLayout() {
    // 不占滚动距离，但始终参与绘制，好每帧记下内容区上沿。
    geometry = const SliverGeometry(visible: true);
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      _paintGhosts(context, offset);
}
