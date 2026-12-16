import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/device_library_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// 本机艺人页的网页样例：打开即是「曲库 → 艺人」列表，点艺人走与真机相同的
/// [openDeviceArtist] → 艺人页。曲目、封面来自 `tool/export_preview_songs.py`
/// 导出的 `preview-songs/`（真实 PC 曲库），简介与照片在线查询。`?theme=light` 切浅色。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _loadSongs();
  ui_web.setPluginHandler(_answer);
  runApp(const _Preview());
}

const _codec = StandardMethodCodec();

final _songs = <Map<String, Object?>>[];
final _covers = <String, Uint8List>{};

Future<void> _loadSongs() async {
  final base = Uri.base
      .replace(fragment: '', query: '')
      .resolve('preview-songs/');
  try {
    final response = await http.get(base.resolve('songs.json'));
    final json = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
    for (final raw in (json['songs'] as List).cast<Map<String, Object?>>()) {
      _songs.add(raw);
      if (raw['cover'] case final String cover) {
        final image = await http.get(base.resolve(cover));
        if (image.statusCode == 200) _covers['t${raw['id']}'] = image.bodyBytes;
      }
    }
  } on Object catch (error) {
    debugPrint('preview songs unavailable: $error');
  }
}

Map<String, Object?> _track(Map<String, Object?> s) => {
  'id': 't${s['id']}',
  'title': s['title'],
  'artist': s['artist'],
  'album': s['album'],
  'albumArtist': s['albumArtist'] ?? s['artist'],
  'durationMs': s['durationMs'],
  'mimeType': 'audio/${(s['codec'] as String? ?? 'flac').toLowerCase()}',
  'fileName':
      '${s['title']}.${(s['codec'] as String? ?? 'flac').toLowerCase()}',
  'sampleRateHz': s['sampleRate'],
  'clipStartMs': 0,
  'clipEndMs': 0,
  'hasArtwork': _covers.containsKey('t${s['id']}'),
  'favorite': s['liked'] == true,
  'trackNumber': s['trackNo'],
  'discNumber': s['discNo'],
};

Map<String, Object?> _entry(Map<String, Object?> s) => {
  'id': 't${s['id']}',
  'title': s['title'],
  'subtitle': s['artist'],
  'count': 0,
  'track': _track(s),
};

Map<String, Object?> _page(List<Map<String, Object?>> rows, int page) => {
  'total': rows.length,
  'entries': rows.skip((page - 1) * 50).take(50).toList(),
};

Map<String, List<Map<String, Object?>>> get _byArtist {
  final artists = <String, List<Map<String, Object?>>>{};
  for (final s in _songs) {
    (artists[s['artist'] as String] ??= []).add(s);
  }
  return artists;
}

Object? _collection(Map<Object?, Object?> args) {
  final page = args['page'] as int? ?? 1;
  final query = (args['query'] as String? ?? '').toLowerCase();
  if (args['parentKind'] == 'artist') {
    final name = (args['parentId'] as String).substring('artist:'.length);
    return _page([
      for (final s in _byArtist[name] ?? const []) _entry(s),
    ], page);
  }
  if (args['kind'] == 'artists') {
    final rows = [
      for (final MapEntry(key: name, value: songs) in _byArtist.entries)
        if (query.isEmpty || name.toLowerCase().contains(query))
          {
            'id': 'artist:$name',
            'title': name,
            'subtitle': '',
            'count': songs.length,
            'coverId': 't${songs.first['id']}',
          },
    ]..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
    return _page(rows, page);
  }
  return _page(const [], page);
}

Object? _handle(MethodCall call) {
  final args = (call.arguments as Map?) ?? const {};
  return switch (call.method) {
    'collection' => _collection(args),
    'artwork' => _covers[args['id']],
    'isFavorite' => false,
    _ => null,
  };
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

/// 按专辑归组的样例本机专辑，供艺人页对上专辑键、打开专辑页。
class _Library implements LocalMusicLibrary {
  @override
  Stream<LocalScanSnapshot> get scanProgress => const Stream.empty();

  List<Map<String, Object?>> _albumRows() {
    final albums = <String, List<Map<String, Object?>>>{};
    for (final s in _songs) {
      final owner = s['albumArtist'] ?? s['artist'];
      (albums['${s['album']}\u0000$owner'] ??= []).add(s);
    }
    return [
      for (final MapEntry(key: key, value: songs) in albums.entries)
        {
          'id': 'album:$key',
          'title': songs.first['album'],
          'albumArtist': songs.first['albumArtist'] ?? songs.first['artist'],
          'trackCount': songs.length,
          'durationMs': songs.fold<int>(
            0,
            (sum, s) => sum + (s['durationMs'] as int),
          ),
          'year': 2023,
          'lead': _track(songs.first),
        },
    ];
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
  }) async {
    final rows = [
      for (final row in _albumRows())
        if ((albumArtist == null || row['albumArtist'] == albumArtist) &&
            (query.isEmpty ||
                (row['title'] as String).toLowerCase().contains(
                  query.toLowerCase(),
                )))
          row,
    ];
    return LocalAlbumPage.fromMap({
      'albums': rows.take(limit).toList(),
      'totalCount': rows.length,
      'nextOffset': null,
    });
  }

  @override
  Future<List<LocalMusicTrack>> albumTracks(String albumId) async {
    final row = _albumRows().firstWhere((r) => r['id'] == albumId);
    return [
      for (final s in _songs)
        if (s['album'] == row['title'] &&
            (s['albumArtist'] ?? s['artist']) == row['albumArtist'])
          LocalMusicTrack.fromMap(_track(s)),
    ];
  }

  @override
  Future<LocalTrackPage> tracks({
    String query = '',
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 50,
  }) async => LocalTrackPage(
    tracks: _songs
        .skip(offset)
        .take(limit)
        .map(_track)
        .map(LocalMusicTrack.fromMap)
        .toList(),
    totalCount: _songs.length,
  );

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

  @override
  void dispose() {
    _player.dispose();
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
      home: DeviceLibraryPage(
        library: _library,
        startTab: LocalCollectionKind.artists,
      ),
    );
  }
}
