import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/single_pointer_guard.dart';

/// 侧边菜单的弹出路由：从左侧滑入，盖住迷你播放条和底栏。
///
/// 点遮罩或系统返回键收起；在面板上向左拖动跟手收起，松手时按手指速度接着滑完，
/// 不够远也不够快就弹回。进度经 [progress] 交给外壳，让背后的首页跟着轻微右移。
///
/// 首页右滑打开时，手指拖动期间由 `SideMenuSwipe` 画预览，松手后才推入本路由：
/// 推路由会取消正按着的手指。[startAt] 是松手时面板露出的比例，路由从那里按
/// [startVelocity] 接着滑开，画面不跳。
class SideMenuRoute extends PopupRoute<void> {
  SideMenuRoute({
    required this.builder,
    required this.label,
    required Duration duration,
    required Duration reverseDuration,
    this.progress,
    this.startAt,
    this.startVelocity = 0,
  }) : _duration = duration,
       _reverseDuration = reverseDuration;

  final WidgetBuilder builder;
  final String label;
  final Duration _duration, _reverseDuration;

  /// 面板当前露出的比例（0–1，已过曲线），外壳据此移动首页。
  final ValueNotifier<double>? progress;

  /// 跟手打开时松手的位置与速度（面板宽度每秒）；为空时按常规动画打开。
  final double? startAt;
  final double startVelocity;

  /// 松手时收起还是打开：甩得够快按方向走，否则看是否过半。
  /// [velocity] 以面板宽度每秒计，向右为正。
  static bool shouldClose(double value, double velocity) =>
      velocity < -1.2 || (velocity <= 1.2 && value < .5);

  /// 按剩余距离和手指速度算续滑时长：甩得快就滑得快，慢慢松手也不会拖沓。
  static Duration settleDuration(double distance, double velocity) => Duration(
    milliseconds: (distance / math.max(velocity.abs(), 2.4) * 1000)
        .clamp(120, 300)
        .round(),
  );

  /// 进场减速、退场加速：面板快出慢停，收起时干脆地离开。
  static const _enter = Cubic(0.05, 0.7, 0.1, 1.0);
  static const _exit = Cubic(0.3, 0.0, 0.8, 0.15);

  static double panelWidth(double screen) => (screen * .7).clamp(0, 272);

  /// 跟手拖动及松手后的续滑不过曲线，面板与手指同步。
  final _dragging = ValueNotifier(false);
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: animation!,
    curve: _enter,
    reverseCurve: _exit,
  );
  var _disposed = false;
  bool _cancelled = false;
  bool _userDragging = false;

  double get _shown => _dragging.value ? animation!.value : _curved.value;

  @override
  void install() {
    super.install();
    animation!.addListener(_report);
  }

  void _report() => progress?.value = _shown;

  @override
  TickerFuture didPush() {
    final pushed = super.didPush();
    final from = startAt;
    if (from == null) return pushed;
    // 接住预览：停下常规进场，从松手处跟手续滑。
    _dragging.value = true;
    controller!.value = from;
    return _open(startVelocity);
  }

  @override
  Duration get transitionDuration => _duration;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => label;

  @override
  Color get barrierColor => const Color(0x00000000);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final width = panelWidth(MediaQuery.sizeOf(context).width);
    return SideMenuFrame(
      animation: Listenable.merge([animation, _dragging]),
      shown: () => _shown,
      panel: (panel) => SinglePointerGuard(
        onBegin: () => _cancelled = false,
        onAbort: () => _cancelled = true,
        child: GestureDetector(
          onHorizontalDragStart: (_) => _startDrag(),
          onHorizontalDragUpdate: (d) {
            if (!_cancelled) controller!.value += d.primaryDelta! / width;
          },
          onHorizontalDragEnd: (d) =>
              _endDrag((d.primaryVelocity ?? 0) / width),
          onHorizontalDragCancel: () => _endDrag(0, cancelled: true),
          // 手指拖着菜单时，第二指落在移动中的菜单项上不能执行该项。
          child: ValueListenableBuilder<bool>(
            valueListenable: _dragging,
            builder: (_, moving, child) =>
                AbsorbPointer(absorbing: moving, child: child),
            child: panel,
          ),
        ),
      ),
      child: child,
    );
  }

  void _startDrag() {
    // 从曲线上的位置接手，手指按下时面板不跳。
    controller!.value = _shown;
    _userDragging = true;
    _dragging.value = true;
    navigator?.didStartUserGesture();
  }

  /// [velocity] 以面板宽度每秒计，向右为正。
  void _endDrag(double velocity, {bool cancelled = false}) {
    if (!_userDragging) return;
    _userDragging = false;
    final value = controller!.value;
    navigator?.didStopUserGesture();
    if (!cancelled && !_cancelled && shouldClose(value, velocity)) {
      navigator?.pop();
      controller!.animateBack(
        0,
        duration: settleDuration(value, velocity),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    _open(cancelled || _cancelled ? 0 : velocity);
  }

  /// 从当前位置滑到全开，滑完回到按曲线显示。
  TickerFuture _open(double velocity) {
    final settle = controller!.animateTo(
      1,
      duration: settleDuration(1 - controller!.value, velocity),
      curve: Curves.easeOutCubic,
    );
    settle.whenCompleteOrCancel(() {
      if (!_disposed) _dragging.value = false;
    });
    return settle;
  }

  @override
  void dispose() {
    _disposed = true;
    // 进度随退场动画回到 0；这里不再写，外壳可能已先一步释放。
    animation?.removeListener(_report);
    _curved.dispose();
    _dragging.dispose();
    super.dispose();
  }
}

/// 遮罩加从左侧滑入的面板。路由与首页右滑的跟手预览共用，交接时画面一致。
///
/// [shown] 读面板露出的比例（0–1），[animation] 变化时重读；[panel] 可给面板
/// 包一层手势。
class SideMenuFrame extends StatelessWidget {
  const SideMenuFrame({
    super.key,
    required this.animation,
    required this.shown,
    required this.child,
    this.panel,
  });

  final Listenable animation;
  final ValueGetter<double> shown;
  final Widget Function(Widget panel)? panel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final width = SideMenuRoute.panelWidth(MediaQuery.sizeOf(context).width);
    final slide = AnimatedBuilder(
      animation: animation,
      builder: (context, child) => FractionalTranslation(
        translation: Offset(shown() - 1, 0),
        child: child,
      ),
      // 面板只光栅化一次，滑动时只移动图层。
      child: RepaintBoundary(child: child),
    );
    return Stack(
      children: [
        // 遮罩画在这里，随拖动同步变淡；点击交给路由自带的屏障。
        IgnorePointer(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) =>
                Opacity(opacity: shown().clamp(0.0, 1.0), child: child),
            child: ColoredBox(
              color: Colors.black.withValues(alpha: c.isDark ? .5 : .22),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: width,
          child: panel?.call(slide) ?? slide,
        ),
      ],
    );
  }
}
