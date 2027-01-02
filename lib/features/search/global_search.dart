import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../connect/connected_device.dart';
import '../library/unified_search_page.dart';
import '../settings/settings_catalog.dart';
import '../settings/settings_routes.dart';
import 'global_search_page.dart';
import 'search_shortcut.dart';

/// 打开全局搜索：在曲库搜索之上，先列出匹配的功能入口和设置项。
/// 有本机曲库时用曲库搜索页，经 [GlobalSearchScope] 把这两组插在结果最前；
/// iOS 搜索已导入的音乐和歌单，样例无曲库时只搜功能和设置。
void openGlobalSearch(
  NavigatorState navigator, {
  LocalMusicLibrary? library,
  required List<SearchShortcut> shortcuts,
}) {
  navigator.push(globalSearchRoute(library: library, shortcuts: shortcuts));
}

Route<void> globalSearchRoute({
  LocalMusicLibrary? library,
  required List<SearchShortcut> shortcuts,
}) {
  final sections = GlobalSearchSections(shortcuts);
  return CupertinoPageRoute<void>(
    settings: const RouteSettings(name: 'memory/global-search'),
    builder: (context) => switch (library) {
      final library? => GlobalSearchScope(
        sections: sections,
        child: UnifiedSearchPage(library: library, memoryKey: 'global-search'),
      ),
      null => GlobalSearchPage(sections: sections),
    },
  );
}

/// 让曲库搜索页变成全局搜索：换成全局提示语，并在「全部」分类的结果前插入功能与设置。
class GlobalSearchScope extends InheritedWidget {
  const GlobalSearchScope({
    super.key,
    required this.sections,
    required super.child,
  });

  final GlobalSearchSections sections;

  static GlobalSearchScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlobalSearchScope>();

  @override
  bool updateShouldNotify(GlobalSearchScope old) => old.sections != sections;
}

/// 「功能」与「设置」两组结果。设置索引按语言和已连接电脑缓存。
class GlobalSearchSections {
  GlobalSearchSections(this.shortcuts);
  final List<SearchShortcut> shortcuts;

  static const _settingLimit = 6;

  SettingsSearchIndex? _index;
  (AppLocalizations, String?)? _scope;

  SettingsSearchIndex _indexFor(BuildContext context) {
    final scope = (context.l10n, ConnectedDevice.of(context).name);
    if (scope != _scope || _index == null) {
      _scope = scope;
      _index = SettingsSearchIndex(scope.$1, deviceName: scope.$2);
    }
    return _index!;
  }

  List<Widget> slivers(BuildContext context, String query) {
    final l10n = context.l10n;
    final terms = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((t) => t.isEmpty);
    if (terms.isEmpty) return const [];
    final features = shortcuts.where((s) => s.matches(terms)).toList();
    final settings = _indexFor(context).search(query).take(_settingLimit);
    return [
      if (features.isNotEmpty)
        _section(context, l10n.searchFeatures, [
          for (final s in features)
            ListTile(
              leading: Icon(s.icon),
              title: Text(s.label),
              onTap: () => s.onOpen(context),
            ),
        ]),
      if (settings.isNotEmpty)
        _section(context, l10n.settings, [
          for (final hit in settings)
            ListTile(
              leading: Icon(hit.page.icon),
              title: Text(hit.label),
              subtitle: Text(hit.path),
              onTap: () => pushSettingsPage(
                Navigator.of(context),
                hit.page.id,
                rowId: hit.rowId,
              ),
            ),
        ]),
    ];
  }

  Widget _section(BuildContext context, String title, List<Widget> rows) =>
      SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
          SliverList.list(children: rows),
        ],
      );
}
