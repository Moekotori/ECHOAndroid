import 'package:material_ui/material_ui.dart';

import '../design/page_surface.dart';
import '../design/page_memory.dart';
import 'remembered_routes.dart';

/// 标签内的导航栈：子页面在标签内推入，底栏与迷你条保持可见。
///
/// 只有当前标签响应系统返回键；封面等共享元素由自带的 [HeroController] 过渡。
class TabNavigator extends StatefulWidget {
  const TabNavigator({
    super.key,
    required this.root,
    this.memoryKey,
    this.restoreRoute,
  });

  final String? memoryKey;
  final Route<void>? Function(RouteSettings settings)? restoreRoute;

  /// 栈底页面，只在首次创建时构建一次。
  final WidgetBuilder root;

  @override
  State<TabNavigator> createState() => _TabNavigatorState();
}

class _TabNavigatorState extends State<TabNavigator> {
  final _nav = GlobalKey<NavigatorState>();
  late final _memory = RememberedRoutes(
    widget.memoryKey == null ? null : PageMemory.maybeOf(context),
    widget.memoryKey ?? '',
  );
  final _hero = HeroController(
    createRectTween: (begin, end) =>
        MaterialRectArcTween(begin: begin, end: end),
  );

  @override
  void dispose() {
    _hero.dispose();
    super.dispose();
  }

  /// 同一个 Navigator 实例：显隐变化时重建这里，Navigator 不会收到新配置。
  /// 换成新实例会让它对栈里每条路由调用 changedExternalState，整页重建，
  /// 所以只在调用方给了新配置（[didUpdateWidget]）时才换。
  Widget? _navigator;

  @override
  void didUpdateWidget(TabNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _navigator = null;
  }

  Widget _buildNavigator() => Navigator(
    key: _nav,
    observers: [_hero, if (widget.memoryKey != null) _memory],
    onGenerateInitialRoutes: (_, _) => [
      _root(const RouteSettings(name: Navigator.defaultRouteName)),
      for (final settings in _memory.saved)
        ?widget.restoreRoute?.call(settings),
    ],
    onGenerateRoute: _root,
  );

  @override
  Widget build(BuildContext context) {
    final active = TickerMode.valuesOf(context).enabled;
    return NavigatorPopHandler<Object?>(
      enabled: active,
      // 同一路由上的其他 PopScope 拦截返回时，隐藏标签也会收到通知。
      onPopWithResult: active ? (_) => _nav.currentState?.maybePop() : null,
      child: _navigator ??= _buildNavigator(),
    );
  }

  Route<void> _root(RouteSettings settings) => PageRouteBuilder<void>(
    settings: settings,
    transitionDuration: Duration.zero,
    pageBuilder: (context, _, _) =>
        // 同一个子组件实例：换背景、换主题只重画底，不重建栈底页面。
        PageSurface(child: widget.root(context)),
  );
}
