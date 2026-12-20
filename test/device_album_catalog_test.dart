import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/features/library/album_page.dart';
import 'package:echo_mobile/features/library/device_album_catalog.dart';
import 'package:echo_mobile/features/library/device_playlist_actions.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:echo_mobile/features/library/track.dart';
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

class _PagedAlbum extends _Library implements LocalAlbumTrackPages {
  final offsets = <int>[];
  bool failOnce = true;
  @override
  Future<({LocalTrackPage page, Duration duration})> albumTrackPage(
    String albumId, {
    required int offset,
    required int limit,
  }) async {
    offsets.add(offset);
    if (offset == 1000 && failOnce) {
      failOnce = false;
      throw Exception('Temporary album read failure');
    }
    final end = (offset + limit).clamp(0, 1001);
    return (
      page: LocalTrackPage(
        totalCount: 1001,
        nextOffset: end == 1001 ? null : end,
        tracks: [
          for (var i = offset; i < end; ++i)
            LocalMusicTrack.fromMap({
              ..._track('${i + 1}', artwork: false),
              'albumId': albumId,
            }),
        ],
      ),
      duration: const Duration(minutes: 3003),
    );
  }
}

void main() {
  testWidgets('专辑详情跨页直达第 1001 首并从该曲播放', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = _PagedAlbum();
    final player = PlayerController();
    addTearDown(player.dispose);
    const channel = MethodChannel('app.echo.platform/library');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'isAlbumFavorite' ? false : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final album = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('a', lead: _track('1', artwork: false))),
    )!;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        locale: const Locale('zh'),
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
    expect(find.textContaining('1,001 首'), findsOneWidget);
    expect(library.offsets, [0]);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 3 && find.text('Song 1001').evaluate().isEmpty; i++) {
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(library.offsets, contains(1000));
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();
    expect(library.offsets.where((value) => value == 1000), hasLength(2));
    expect(find.text('Song 1001'), findsOneWidget);
    await tester.ensureVisible(find.text('Song 1001'));
    await tester.tap(find.text('Song 1001'));
    await tester.pump();
    expect(player.track?.id, '1001');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('无键专辑按代表曲目找回正确专辑，专辑和单曲红心互不影响，单曲可加入歌单', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = _Library()
      ..albumTrackRows = [
        {..._track('1', artwork: false), 'favorite': true},
        {..._track('2', artwork: false), 'favorite': true},
      ];
    final player = PlayerController();
    addTearDown(player.dispose);
    const channel = MethodChannel('app.echo.platform/library');
    var albumLiked = false;
    final liked = {'1', '2'};
    final added = <String>[];
    final albumWrites = <String>[];
    final ratings = <int?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'trackRating':
          return 0;
        case 'setTrackRating':
          expect(args!['id'], '1');
          ratings.add(args['rating'] as int?);
          return ratings.last ?? 0;
        case 'isAlbumFavorite':
          expect(args!['albumId'], 'a');
          return albumLiked;
        case 'setAlbumFavorite':
          albumWrites.add(args!['albumId'] as String);
          albumLiked = args['favorite'] as bool;
          return null;
        case 'isFavorite':
          return liked.contains(args!['trackId']);
        case 'playlistTargets':
          return [
            {'id': 'p', 'title': 'Morning', 'count': 0, 'contains': 0},
          ];
        case 'collection':
          return {'total': liked.length, 'entries': []};
        case 'collectionChange':
          if (args!['action'] == 'toggleFavorite') {
            final id = args['trackId'] as String;
            if (!liked.remove(id)) liked.add(id);
            return liked.contains(id);
          }
          expect(args['id'], 'p');
          expect(args['action'], 'addMany');
          added.addAll((args['trackIds'] as List).cast<String>());
          return {'added': 1, 'present': 0, 'skipped': 0};
        case 'artwork':
          return null;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final lead = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('a', lead: _track('1', artwork: false))),
    )!.lead;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [EchoColors.light]),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ConnectedDevice(
          name: null,
          sample: false,
          child: PlayerScope(
            player: player,
            child: AlbumPage(
              album: Album(title: 'Blue', artist: 'Guest', lead: lead),
              source: DeviceAlbumCatalog.source,
              catalog: DeviceAlbumCatalog(library),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Song 1'), findsOneWidget);
    // Both songs are liked. The independent album heart is still empty.
    await tester.tap(find.bySemanticsLabel('收藏专辑'));
    await tester.pumpAndSettle();
    expect(albumLiked, isTrue);
    await tester.tap(find.bySemanticsLabel('取消收藏专辑'));
    await tester.pumpAndSettle();
    expect(albumWrites, ['a', 'a']);
    expect(liked, {'1', '2'});
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.favorite_rounded).last);
    await tester.pumpAndSettle();
    expect(liked, {'2'});
    expect(albumLiked, isFalse);
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Morning'));
    await tester.pumpAndSettle();
    expect(added, ['1']);
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('4 星'));
    await tester.pumpAndSettle();
    expect(ratings, [4]);
    await tester.pumpWidget(const SizedBox());
  });

  test('不根据同名专辑误选发行版本', () async {
    final catalog = DeviceAlbumCatalog(_Library());
    final lead = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(_album('unmatched', lead: _track('42'))),
    )!.lead;
    expect(
      await catalog.resolve(Album(title: 'Blue', artist: 'Band', lead: lead)),
      isNull,
    );
    final keyed = displayDeviceAlbum(
      LocalMusicAlbum.fromMap(
        _album('b', lead: {..._track('42'), 'albumId': 'b'}),
      ),
    )!.lead;
    expect(
      (await catalog.resolve(
        Album(title: 'Blue', artist: 'Band', lead: keyed),
      ))?.id,
      'b',
    );
  });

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
