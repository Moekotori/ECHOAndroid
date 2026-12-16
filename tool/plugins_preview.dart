import 'dart:async';
import 'dart:convert';

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_appearance_page.dart';
import 'package:echo_mobile/features/plugins/plugin_controller.dart';
import 'package:echo_mobile/features/plugins/plugin_detail_page.dart';
import 'package:echo_mobile/features/plugins/plugin_layout_page.dart';
import 'package:echo_mobile/features/plugins/plugin_page.dart';
import 'package:echo_mobile/features/plugins/plugin_scaffold.dart';
import 'package:echo_mobile/features/plugins/plugin_sources_page.dart';
import 'package:echo_mobile/features/plugins/plugin_surface.dart';
import 'package:echo_mobile/features/plugins/plugin_widgets.dart';
import 'package:echo_mobile/features/plugins/plugins_page.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 插件管理的网页样例：打开即是装了三个插件的「插件」页，脚本运行时由样例数据应答。
/// `?page=detail|layout|appearance|sources|source` 直接进入对应页面；
/// `?page=slots` 看插件放在首页和播放器里的卡片，`?page=studio` 看插件的独立页面，
/// 这两页默认正在播放一首样例曲目，`?idle=1` 改成没有曲目；
/// `?empty=1` 从没有插件开始；`?web=1` 模拟没有脚本运行时的界面预览；
/// `?theme=dark` 切深色。
void main() => runApp(const PluginsPreview());

const _dashboard = 'echo.sample.custom-dashboard';
const _source = 'echo.sample.custom-source';

const _tracks = [
  ('夜航星', '不才', '夜航星', 271),
  ('春风十里', '鹿先森乐队', '所有的酒，都不如你', 312),
  ('Daylight', 'David Kushner', 'Daylight', 213),
  ('晚风心里吹', '阿梨粤', '晚风心里吹', 236),
  ('Blue', 'yung kai', 'Blue', 215),
  ('Golden Hour', 'JVKE', 'this is what ____ feels like', 209),
  ('若月亮没来', '王宇宙Leto', '若月亮没来', 196),
  ('Stay With Me', '松原みき', 'Pocket Park', 318),
];

/// 只在内存里记插件状态的脚本运行时。
class _Runtime implements PluginRuntime {
  _Runtime(this._plugins);
  final List<Map<String, Object?>> _plugins;
  final _events = StreamController<Map<String, Object?>>.broadcast();

  Map<String, Object?> get _snapshot => {
    'loaded': true,
    'plugins': [for (final plugin in _plugins) Map.of(plugin)],
  };

  void _change(String id, void Function(Map<String, Object?> plugin) change) {
    change(_plugins.firstWhere((p) => p['id'] == id));
    _events.add(_snapshot);
  }

  @override
  Stream<Map<String, Object?>> get snapshots => _events.stream;

  @override
  Future<Map<String, Object?>> start() async => _snapshot;

  @override
  Future<void> setEnabled(String id, bool enabled) async =>
      _change(id, (p) => p['enabled'] = enabled);

  @override
  Future<void> setGrant(String id, String permission, bool granted) async =>
      _change(id, (p) {
        final grants = {...p['grants']! as List};
        granted ? grants.add(permission) : grants.remove(permission);
        p['grants'] = grants.toList();
      });

  @override
  Future<void> delete(String id) async {
    _plugins.removeWhere((p) => p['id'] == id);
    _events.add(_snapshot);
  }

  PluginSourcePage _page(String? collection, String query) {
    final q = query.toLowerCase();
    return PluginSourcePage.fromMap({
      'hasMore': false,
      'collections': [
        if (collection == null && q.isEmpty) ...[
          {'id': 'a1', 'title': '夜航星', 'kind': 'album', 'subtitle': '不才'},
          {'id': 'p1', 'title': '深夜通勤', 'kind': 'playlist', 'subtitle': '9 首'},
        ],
      ],
      'tracks': [
        for (final (i, (title, artist, album, seconds)) in _tracks.indexed)
          if ('$title $artist'.toLowerCase().contains(q))
            {
              'id': 't$i',
              'title': title,
              'artist': artist,
              'album': album,
              'durationMs': seconds * 1000,
            },
      ],
    });
  }

  @override
  Future<PluginSourcePage> browseSource(
    String id,
    String? collection,
    int page,
  ) async => _page(collection, '');

  @override
  Future<PluginSourcePage> searchSource(
    String id,
    String query,
    int page,
  ) async => _page(null, query);

  @override
  Future<bool> exportPackage(String id) async => true;

  @override
  Future<String?> importPackage() async => null;

  @override
  void onTransport(void Function(String command, int? positionMs)? listener) {}

  @override
  Future<void> close() => _events.close();

  /// 其余调用（参数同步、播放快照、导入安装等）在样例里不做事。
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

Future<List<Map<String, Object?>>> _samplePlugins() async {
  final manifest =
      jsonDecode(
            await rootBundle.loadString(
              'examples/plugins/custom-dashboard/echo-plugin.json',
            ),
          )
          as Map<String, Object?>;
  return [
    {
      'id': _dashboard,
      'name': manifest['name'],
      'version': manifest['version'],
      'summary': manifest['summary'],
      'enabled': true,
      'requested': manifest['permissions'],
      'grants': [
        'ui.home',
        'ui.player',
        'ui.page',
        'playback.read',
        'playback.control',
      ],
      'logs': [
        '21:04:11  activated',
        '21:04:11  storage: 3 keys restored',
        '21:06:42  refresh · 夜航星',
      ],
      'mobile': jsonEncode(manifest['mobile']),
    },
    {
      'id': _source,
      'name': '示例音源',
      'version': '1.0.2',
      'summary': '从自建服务器搜索并播放曲目',
      'enabled': true,
      'requested': ['source.provider', 'network', 'storage'],
      'grants': ['source.provider', 'network'],
      'logs': const <String>[],
    },
    {
      'id': 'echo.sample.lyrics',
      'name': 'Lyrics Finder',
      'version': '0.4.0',
      'summary': '为没有歌词的曲目查找候选',
      'enabled': false,
      'requested': ['lyrics.provider', 'network'],
      'grants': const <String>[],
      'logs': const <String>[],
    },
  ];
}

class PluginsPreview extends StatefulWidget {
  const PluginsPreview({super.key, this.query});

  /// 不给时读网址里的参数；截图测试直接传入。
  final Map<String, String>? query;

  @override
  State<PluginsPreview> createState() => _PreviewState();
}

class _PreviewState extends State<PluginsPreview> {
  late final _query = widget.query ?? Uri.base.queryParameters;
  final _player = PlayerController();
  PluginController? _plugins;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final controller = PluginController(
      player: _player,
      runtime: _query['web'] == '1'
          ? null
          : _Runtime(_query['empty'] == '1' ? [] : await _samplePlugins()),
    );
    await controller.start();
    if (_query['idle'] != '1') {
      final library = SampleLibrary();
      _player.play(
        library.track('l8'),
        queue: library.local,
        from: const Duration(seconds: 84),
      );
    }
    if (_query['web'] == '1' && _query['empty'] != '1') {
      await controller.installExample();
    }
    if (mounted) setState(() => _plugins = controller);
  }

  @override
  void dispose() {
    _plugins?.dispose();
    _player.dispose();
    super.dispose();
  }

  Widget get _home => switch (_query['page']) {
    'detail' => const PluginDetailPage(pluginId: _dashboard),
    'layout' => const PluginLayoutPage(),
    'appearance' => const PluginAppearancePage(),
    'sources' => const PluginSourcesPage(),
    'slots' => const _Slots(),
    'studio' => const PluginPage(pluginId: _dashboard, surfaceId: 'studio'),
    'source' => Builder(
      builder: (context) => _OpenSource(
        open: () => openPluginSources(context, pluginId: _source),
      ),
    ),
    _ => PluginsPage(onBack: () {}),
  };

  @override
  Widget build(BuildContext context) {
    final light = echoTheme(Brightness.light);
    final dark = echoTheme(Brightness.dark);
    final plugins = _plugins;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      theme: light,
      darkTheme: dark,
      themeMode: _query['theme'] == 'dark' ? ThemeMode.dark : ThemeMode.light,
      // 与应用外壳一致：页面画在一层底色 Material 上，轻提示浮在最上面。
      builder: (context, child) => EchoPalettes(
        light: light.extension()!,
        dark: dark.extension()!,
        child: Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: plugins == null
              ? const SizedBox.shrink()
              : PluginScope(
                  controller: plugins,
                  child: ToastHost(bottom: 24, child: child!),
                ),
        ),
      ),
      home: _home,
    );
  }
}

/// 插件放进首页和播放器的卡片，按宿主页面里的宽度和边距排出来。
class _Slots extends StatelessWidget {
  const _Slots();

  @override
  Widget build(BuildContext context) => const PluginScaffold(
    title: '插件卡片',
    slivers: [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: PluginHeading('首页'),
            ),
            PluginSlot(slot: 'home'),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: PluginHeading('播放器'),
            ),
            PluginSlot(slot: 'player'),
          ],
        ),
      ),
    ],
  );
}

/// 进入样例后直接推入某个音源的浏览页。
class _OpenSource extends StatefulWidget {
  const _OpenSource({required this.open});
  final VoidCallback open;

  @override
  State<_OpenSource> createState() => _OpenSourceState();
}

class _OpenSourceState extends State<_OpenSource> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.open());
  }

  @override
  Widget build(BuildContext context) => const PluginSourcesPage();
}
