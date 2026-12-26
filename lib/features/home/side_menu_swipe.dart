import 'package:material_ui/material_ui.dart';

import '../../design/single_pointer_guard.dart';
import 'side_menu.dart';
import 'side_menu_route.dart';

/// 在首页上向右滑打开侧边菜单，面板跟着手指滑出。
///
/// 横排货架等自带横向滑动的区域先接手势，其余地方右滑都能拉出菜单。拖动期间菜单
/// 画在根导航的浮层里（推路由会取消正按着的手指）；松手后按位置和速度决定：打开就
/// 推入 [SideMenuRoute] 从松手处接着滑开，菜单经同一个 key 连同状态移进路由；
/// 收回就把预览滑回去再拿掉。
class SideMenuSwipe extends StatefulWidget {
  const SideMenuSwipe({super.key, required this.services, required this.child});

  /// 为空时不响应滑动（如平板横屏，侧栏常驻）。
  final SideMenuServices? services;
  final Widget child;

  @override
  State<SideMenuSwipe> createState() => _SideMenuSwipeState();
}

class _SideMenuSwipeState extends State<SideMenuSwipe>
    with SingleTickerProviderStateMixin {
  /// 预览面板露出的比例，与路由的跟手位置同一含义。
  late final _shown = AnimationController(vsync: this)..addListener(_report);
  OverlayEntry? _preview;
  GlobalKey? _menu;
  double _width = 300;
  bool _cancelled = false;

  void _report() {
    if (_preview != null) widget.services?.progress?.value = _shown.value;
  }

  void _start(DragStartDetails _) {
    _shown.stop();
    _width = SideMenuRoute.panelWidth(MediaQuery.sizeOf(context).width);
  }

  void _update(DragUpdateDetails d) {
    if (_cancelled) return;
    final delta = d.primaryDelta! / _width;
    if (_preview == null) {
      if (delta <= 0) return;
      _show();
    }
    _shown.value += delta;
  }

  void _show() {
    final services = widget.services!;
    final pages = Navigator.of(context);
    final menu = _menu = GlobalKey(debugLabel: 'side menu');
    final entry = _preview = OverlayEntry(
      builder: (_) => IgnorePointer(
        child: SideMenuFrame(
          animation: _shown,
          shown: () => _shown.value,
          child: SideMenu(key: menu, services: services, pages: pages),
        ),
      ),
    );
    Navigator.of(context, rootNavigator: true).overlay!.insert(entry);
  }

  /// [velocity] 以面板宽度每秒计，向右为正。
  void _release(double velocity, {bool cancelled = false}) {
    if (_preview == null) return;
    final value = _shown.value;
    if (cancelled ||
        _cancelled ||
        widget.services == null ||
        SideMenuRoute.shouldClose(value, velocity)) {
      _shown
          .animateBack(
            0,
            duration: SideMenuRoute.settleDuration(value, velocity),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(() {
            // 收回途中又被拉住时不拿掉，接着跟手。
            if (mounted && _shown.value == 0) _hide();
          });
      return;
    }
    // 推路由与拿掉预览在同一帧生效，菜单经 key 移进路由，不重建。
    showSideMenu(
      context,
      widget.services!,
      menuKey: _menu,
      from: value,
      velocity: velocity,
    );
    _hide();
  }

  void _hide() {
    _preview?.remove();
    _preview = null;
    _menu = null;
    _shown.value = 0;
  }

  @override
  void dispose() {
    if (_preview != null) {
      widget.services?.progress?.value = 0;
      _preview!.remove();
      _preview = null;
    }
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 关掉时只撤手势、留着这一层，旋转屏幕不会重建下面的滚动列表。
    final on = widget.services != null;
    return SinglePointerGuard(
      onBegin: () => _cancelled = false,
      onAbort: () => _cancelled = true,
      child: GestureDetector(
        onHorizontalDragStart: on ? _start : null,
        onHorizontalDragUpdate: on ? _update : null,
        onHorizontalDragEnd: on
            ? (d) => _release((d.primaryVelocity ?? 0) / _width)
            : null,
        onHorizontalDragCancel: on ? () => _release(0, cancelled: true) : null,
        child: widget.child,
      ),
    );
  }
}
