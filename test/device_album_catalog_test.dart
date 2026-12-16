import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/album_page.dart';
import 'package:echo_mobile/features/library/device_album_catalog.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> _track(String id, {int? number, bool artwork = true}) => {
  'id': id,
  'title': 'Song $id',
  'artist': 'Guest',
  'album': 'Blue',
  'albumArtist': 'Band',
  'durationMs': 180000,
  'fileName': '$id.flac',
  'clipStartMs': 0,
  'clipEndMs': 0,
  'hasArtwork': artwork,
  'trackNumber': number,
  'discNumber': 0,
  'year': 2001,
};

Map<String, Object?> _album(String id, {Map<String, Object?>? lead}) => {
  'id': id,
  'title': 'Blue',
  'albumArtist': 'Band',
  'year': 1999,
  'trackCount': 2,
  'durationMs': 360000,
  'lead': lead,
};

class _Library implements LocalMusicLibrary {
  final albumRequests = <String?>[];
  var albumTrackRows = [_track('1', number: 1), _track('2')];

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
    albumRequests.add(albumArtist);
    return LocalAlbumPage.fromMap({
      'albums': [
        _album('a', lead: _track('1')),
        _album('b', lead: _track('3')),
        _album('empty'),
      ],
      'totalCount': 3,
      'nextOffset': null,
    });
  }

  @override
  Future<List<LocalMusicTrack>> albumTracks(String albumId) async =>
      albumTrackRows.map(LocalMusicTrack.fromMap).toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('标签修改后打开的专辑更新曲名并移除已移动的曲目', (tester) async {
    final library = _Library()
      ..albumTrackRows = [
        _track('1', artwork: false),
        _track('2', artwork: false),
      ];
    final player = PlayerController();
    addTearDown(player.dispose);
    final album = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('a', lead: _track('1', artwork: false))),
    )!;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: AlbumPage(
              album: album,
              source: DeviceAlbumCatalog.source,
              catalog: DeviceAlbumCatalog(library),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('Song 2'), findsOneWidget);

    library.albumTrackRows = [
      {..._track('1', artwork: false), 'title': 'Renamed'},
    ];
    localCollectionChanges.value++;
    await tester.pumpAndSettle();

    expect(find.text('Renamed'), findsOneWidget);
    expect(find.text('Song 1'), findsNothing);
    expect(find.text('Song 2'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('本机专辑摘要带专辑艺人、专辑年份与代表曲目的封面', () {
    final page = LocalAlbumPage.fromMap({
      'albums': [_album('a', lead: _track('1')), _album('empty')],
      'totalCount': 2,
      'nextOffset': null,
    });
    final album = displayDeviceAlbum(page.albums.first)!;
    expect(album.id, 'a');
    expect(album.artist, 'Band');
    expect(album.year, 1999);
    expect(album.lead.cover.localTrackId, '1');
    expect(displayDeviceAlbum(page.albums.last), isNull);
  });

  test('专辑曲目带音轨号，读到后同步接口也能取到', () async {
    final catalog = DeviceAlbumCatalog(_Library());
    final album = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('a', lead: _track('1'))),
    )!;
    const source = DeviceAlbumCatalog.source;
    expect(catalog.albumTracks(source, album), isEmpty);

    final tracks = await catalog.loadAlbumTracks(source, album);
    expect(tracks.map((t) => t.trackNumber), [1, null]);
    expect(tracks.first.discNumber, isNull); // 0 表示标签里没有
    expect(catalog.albumTracks(source, album), tracks);
  });

  test('同艺人专辑按专辑艺人查询，排除当前专辑和没有曲目的条目', () async {
    final library = _Library();
    final catalog = DeviceAlbumCatalog(library);
    final album = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('a', lead: _track('1'))),
    )!;
    final more = await catalog.loadMoreAlbums(DeviceAlbumCatalog.source, album);
    expect(library.albumRequests, ['Band']);
    expect(more.map((a) => a.id), ['b']);
  });
}
