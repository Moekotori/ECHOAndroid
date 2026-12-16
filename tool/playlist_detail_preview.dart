import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:echo_link/echo_link.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/library/device_library_sources.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// 本机曲库与歌单的网页样例：打开即是「曲库 → 歌单」列表，点任一歌单进入详情。
/// `?tab=songs` 从曲目分页开始；`?pc=1` 模拟已连上一台电脑（曲库页顶部出现来源切换）。
/// 原生曲库通道由样例数据应答，增删、排序只在本页内生效。`?theme=light` 切浅色。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  ui_web.setPluginHandler(_answer);
  runApp(const _Preview());
}

const _codec = StandardMethodCodec();

const _songs = [
  ('夜航星', '不才', '夜航星', 271),
  ('春风十里', '鹿先森乐队', '所有的酒，都不如你', 312),
  ('Daylight', 'David Kushner', 'Daylight', 213),
  ('晚风心里吹', '阿梨粤', '晚风心里吹', 236),
  ('Blue', 'yung kai', 'Blue', 215),
  ('雨爱', '杨丞琳', '雨爱', 260),
  ('Golden Hour', 'JVKE', 'this is what ____ feels like', 209),
  ('海底', '一支榴莲', '海底', 255),
  ('若月亮没来', '王宇宙Leto', '若月亮没来', 196),
  ('Stay With Me', '松原みき', 'Pocket Park', 318),
  ('起风了', '买辣椒也用券', '起风了', 325),
  ('see you again', 'tyler, the creator', 'Flower Boy', 180),
];

/// 歌单 ID → 名称与成员（曲目下标），按最近修改排列。
final _playlists = <String, (String, List<int>)>{
  'p1': ('深夜通勤', [0, 1, 2, 3, 4, 5, 6, 7, 8]),
  'p2': ('周末慢慢听', [9, 10, 11, 3]),
  'p3': ('Hi-Res 收藏', <int>[]),
};

int _index(String id) => int.parse(id.substring(1));

bool _hit(int i, String query) =>
    query.isEmpty ||
    '${_songs[i].$1} ${_songs[i].$2}'.toLowerCase().contains(query);

Map<String, Object?> _track(int i) {
  final (title, artist, album, seconds) = _songs[i];
  return {
    'id': 't$i',
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': seconds * 1000,
    'mimeType': 'audio/flac',
    'fileName': '$title.flac',
    'sampleRateHz': i.isEven ? 96000 : 44100,
    'clipStartMs': 0,
    'clipEndMs': 0,
    'hasArtwork': true,
    'favorite': i % 4 == 0,
  };
}

Map<String, Object?> _trackEntry(int i) => {
  'id': 't$i',
  'title': _songs[i].$1,
  'subtitle': _songs[i].$2,
  'count': 0,
  'track': _track(i),
};

Map<String, Object?> _page(List<Map<String, Object?>> rows, int page) => {
  'total': rows.length,
  'entries': rows.skip((page - 1) * 50).take(50).toList(),
};

Object? _collection(Map<Object?, Object?> args) {
  final page = args['page'] as int? ?? 1;
  final query = (args['query'] as String? ?? '').toLowerCase();
  if (args['parentKind'] == 'playlist') {
    final members = _playlists[args['parentId']]?.$2 ?? const <int>[];
    return _page([
      for (final i in members)
        if (_hit(i, query)) _trackEntry(i),
    ], page);
  }
  switch (args['kind']) {
    case 'playlists':
      return _page([
        for (final MapEntry(key: id, value: (name, members))
            in _playlists.entries)
          if (query.isEmpty || name.toLowerCase().contains(query))
            {
              'id': id,
              'title': name,
              'subtitle': '',
              'count': members.length,
              'coverId': members.isEmpty ? null : 't${members.first}',
              'editable': true,
            },
      ], page);
    case 'liked':
      return _page([
        for (var i = 0; i < _songs.length; i++)
          if (i % 4 == 0 && _hit(i, query)) _trackEntry(i),
      ], page);
  }
  return _page(const [], page);
}

Object? _change(Map<Object?, Object?> args) {
  final id = args['id'] as String?;
  final ids = [...?(args['trackIds'] as List?)?.cast<String>()];
  switch (args['action']) {
    case 'create':
      final key = 'p${_playlists.length + 1}';
      final rest = {..._playlists};
      _playlists
        ..clear()
        ..[key] = (args['name'] as String, <int>[])
        ..addAll(rest);
      return key;
    case 'rename':
      final (_, members) = _playlists[id]!;
      _playlists[id!] = (args['name'] as String, members);
      return true;
    case 'delete':
      return _playlists.remove(id) != null;
    case 'remove':
      return _playlists[id]!.$2.remove(_index(args['trackId'] as String));
    case 'removeMany':
      final members = _playlists[id]!.$2;
      final before = members.length;
      members.removeWhere((i) => ids.contains('t$i'));
      return before - members.length;
    case 'addMany':
      final members = _playlists[id]!.$2;
      final added = [
        for (final track in ids)
          if (!members.contains(_index(track))) _index(track),
      ];
      members.addAll(added);
      return {'added': added.length, 'present': ids.length - added.length};
    case 'move':
      final members = _playlists[id]!.$2;
      final from = members.indexOf(_index(args['trackId'] as String));
      final to = members.indexOf(_index(args['anchorId'] as String));
      members.insert(to, members.removeAt(from));
      return true;
  }
  return true;
}

Object? _handle(MethodCall call) {
  final args = (call.arguments as Map?) ?? const {};
  switch (call.method) {
    case 'collection':
      return _collection(args);
    case 'collectionChange':
      return _change(args);
    case 'playlistContains':
      final members = _playlists[args['id']]?.$2 ?? const <int>[];
      return [
        for (final id in (args['trackIds'] as List).cast<String>())
          if (members.contains(_index(id))) id,
      ];
    case 'playlistTargets':
      final ids = (args['trackIds'] as List).cast<String>();
      return [
        for (final MapEntry(key: id, value: (name, members))
            in _playlists.entries)
          {
            'id': id,
            'title': name,
            'count': members.length,
            'contains': ids.where((t) => members.contains(_index(t))).length,
            'coverId': members.isEmpty ? null : 't${members.first}',
          },
      ];
    default:
      return null;
  }
}

Future<void> _answer(
  String channel,
  ByteData? data,
  ui.PlatformMessageResponseCallback? callback,
) async {
  if (channel != 'app.echo.platform/library' || data == null) {
    callback?.call(null);
    return;
  }
  final call = _codec.decodeMethodCall(data);
  try {
    callback?.call(_codec.encodeSuccessEnvelope(_handle(call)));
  } on Object catch (error) {
    callback?.call(
      _codec.encodeErrorEnvelope(code: 'preview', message: '$error'),
    );
  }
}

/// 只应答样例页面会用到的曲库查询。
class _Library implements LocalMusicLibrary {
  @override
  Stream<LocalScanSnapshot> get scanProgress => const Stream.empty();

  @override
  Future<LocalTrackPage> tracks({
    String query = '',
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 50,
  }) async {
    final q = query.toLowerCase();
    final rows = [
      for (var i = 0; i < _songs.length; i++)
        if (_hit(i, q)) _track(i),
    ];
    return LocalTrackPage(
      tracks: rows
          .skip(offset)
          .take(limit)
          .map(LocalMusicTrack.fromMap)
          .toList(),
      totalCount: rows.length,
      nextOffset: offset + limit < rows.length ? offset + limit : null,
    );
  }

  @override
  Future<LocalAlbumPage> albums({
    String query = '',
    String? albumArtist,
    String sort = 'album',
    bool descending = false,
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 60,
  }) async => const LocalAlbumPage(albums: [], totalCount: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _light = Uri.base.queryParameters['theme'] == 'light';
  final _player = PlayerController();
  final _library = _Library();
  final _pc = Uri.base.queryParameters['pc'] == '1';
  late final _remote = RemoteController()
    ..open(
      CompanionSession(
        LinkTarget.discovered(
          Uri.parse('http://192.168.1.8:26789'),
          LinkRole.player,
        ),
        client: _pcClient(),
      ),
      sample: false,
    );

  @override
  void dispose() {
    _player.dispose();
    if (_pc) _remote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = echoTheme(Brightness.light);
    final dark = echoTheme(Brightness.dark);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      theme: light,
      darkTheme: dark,
      themeMode: _light ? ThemeMode.light : ThemeMode.dark,
      // 与应用外壳一致：页面画在一层底色 Material 上，轻提示浮在最上面。
      builder: (context, child) => EchoPalettes(
        light: light.extension()!,
        dark: dark.extension()!,
        child: PlayerScope(
          player: _player,
          child: ConnectedDevice(
            name: null,
            sample: true,
            child: Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: ToastHost(bottom: 24, child: child!),
            ),
          ),
        ),
      ),
      home: _pc
          ? DeviceLibrarySources(library: _library, remote: _remote)
          : DeviceLibraryPage(
              library: _library,
              startTab: switch (Uri.base.queryParameters['tab']) {
                'songs' => LocalCollectionKind.songs,
                _ => LocalCollectionKind.playlists,
              },
            ),
    );
  }
}

/// 样例电脑：只应答曲库页用到的状态与曲库目录。
http.Client _pcClient() => MockClient((request) async {
  final payload = switch (request.url.path) {
    '/echo-link/v1/status' => {
      'device': {'name': 'Moe 的台式机'},
      'capabilities': {'playbackControl': true},
      'playback': {'state': 'stopped', 'positionMs': 0, 'durationMs': 0},
    },
    '/echo-link/peer/v1/device' => {
      'device': {'name': 'Moe 的台式机'},
      'capabilities': {'playbackControl': true},
    },
    '/echo-link/peer/v1/catalog' => {
      'catalog': {
        'page': 1,
        'pageSize': 50,
        'total': _songs.length,
        'entries': [
          for (final (i, (title, artist, album, seconds)) in _songs.indexed)
            {
              'id': 'pc-$i',
              'title': title,
              'artist': artist,
              'album': album,
              'durationMs': seconds * 1000,
              'kind': 'track',
              'canPlay': true,
            },
        ],
      },
    },
    _ => <String, Object?>{},
  };
  return http.Response(
    jsonEncode(payload),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});
