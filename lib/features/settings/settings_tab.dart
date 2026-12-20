import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../app/remembered_routes.dart';
import '../../design/page_memory.dart';
import 'settings_routes.dart';
import 'settings_home_page.dart';
import 'settings_nav.dart';

/// 设置标签：自带导航栈，子页面在标签内推入，底栏保持可见。
///
/// 子页面用 iOS 式转场：右侧滑入、底层视差，可从左边缘跟手侧滑返回；
/// 系统返回键先退出子页面。
class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, this.libraryTrackCount, this.initialPage});

  /// 首页「曲库」右侧显示的曲目数。
  final int? libraryTrackCount;

  /// 样例入口：启动后直接推入的子页面 ID。
  final String? initialPage;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final _nav = GlobalKey<NavigatorState>();
  late final _memory = RememberedRoutes(
    PageMemory.maybeOf(context),
    'settings/routes',
  );

  @override
  void initState() {
    super.initState();
    if (widget.initialPage case final page?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(page);
      });
    }
  }

  void _open(String pageId, {String? rowId}) {
    _nav.currentState?.push(_route(pageId, rowId: rowId));
  }

  Route<void> _route(String pageId, {String? rowId}) =>
      CupertinoPageRoute<void>(
        settings: RouteSettings(name: 'memory/settings', arguments: pageId),
        builder: (context) => buildSettingsPage(
          context,
          pageId,
          rowId: rowId,
          onBack: () => _nav.currentState?.maybePop(),
        ),
      );

  Route<void> _root(RouteSettings settings) => PageRouteBuilder<void>(
    settings: settings,
    transitionDuration: Duration.zero,
    pageBuilder: (context, _, _) => SettingsHomePage(
      onOpen: _open,
      libraryTrackCount: widget.libraryTrackCount,
    ),
  );

  List<Route<void>> _initialRoutes() => [
    _root(const RouteSettings(name: Navigator.defaultRouteName)),
    if (widget.initialPage == null)
      for (final s in _memory.saved)
        if (s case RouteSettings(
          name: 'memory/settings',
          arguments: final String id,
        ) when canRestoreSettingsPage(context, id))
          _route(id),
  ];

  /// 同一个 Navigator 实例：显隐变化时不给它新配置，免得栈里每页都被整页重建。
  /// 调用方给了新配置（例如曲目数变化）时才换，让设置首页拿到新值。
  Widget? _navigator;

  @override
  void didUpdateWidget(SettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _navigator = null;
  }

  Widget _buildNavigator() => Navigator(
    key: _nav,
    observers: [_memory],
    onGenerateInitialRoutes: (_, _) => _initialRoutes(),
    onGenerateRoute: _root,
  );

  @override
  Widget build(BuildContext context) {
    final active = TickerMode.valuesOf(context).enabled;
    return NavigatorPopHandler<Object?>(
      enabled: active,
      onPopWithResult: active ? (_) => _nav.currentState?.maybePop() : null,
      child: SettingsNav(open: _open, child: _navigator ??= _buildNavigator()),
    );
  }
}
