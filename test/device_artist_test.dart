import 'dart:async';

import 'package:echo_mobile/features/library/artist_page.dart';
import 'package:echo_mobile/features/library/track_tile.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/connect/connected_device.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/device_album_catalog.dart';
import 'package:echo_mobile/features/library/device_artist.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _track(String id, String album, {String? owner}) => {
  'id': id,
  'title': 'Song $id',
  'artist': 'Aimer',
  'album': album,
  'albumArtist': owner ?? 'Aimer',
  'durationMs': 200000,
  'clipStartMs': 0,
  'clipEndMs': 0,
  'year': 2020,
};

Map<String, Object?> _album(String id, String title, String owner) => {
  'id': id,
  'title': title,
  'albumArtist': owner,
  'year': 2021,
  'trackCount': 1,
  'durationMs': 200000,
  'lead': _track('lead-$id', title, owner: owner),
};

class _Library implements LocalMusicLibrary {
  final queries = <String>[];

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
    queries.add(albumArtist ?? 'q:$query');
    return LocalAlbumPage.fromMap({
      'albums': [
        if (albumArtist == 'Aimer') _album('own', 'Sun', 'Aimer'),
        if (query == 'Duet') _album('guest', 'Duet', 'Various'),
      ],
      'totalCount': 1,
      'nextOffset': null,
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (close, isBand, large) in [
    (false, false, true),
    (false, false, false),
    (true, false, false),
    (false, true, false),
  ]) {
    final label = large
        ? '大型艺人只读取首页概览并提供完整歌曲入口'
        : close
        ? '艺人页关闭后不再追页'
        : isBand
        ? '乐队分页、失败重试和点播续页沿用整组别名'
        : '艺人首页可点播，后页失败只重试未完成批次，搜索覆盖末页';
    testWidgets(label, (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const channel = MethodChannel('app.echo.platform/library');
      final player = _ArtistPlayer();
      final gate = Completer<void>();
      final calls = <int>[];
      final names = isBand ? const ['Aimer', 'Alternative'] : null;
      var fail = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'collection') return null;
        expect(call.arguments['bandNames'], names);
        final n = call.arguments['page'] as int;
        calls.add(n);
        if (n > 1) await gate.future;
        if (!close && n == 3 && fail) {
          fail = false;
          throw PlatformException(code: 'unavailable');
        }
        return {
          'total': large ? 120000 : 250,
          'entries': [
            for (var i = (n - 1) * 50; i < n * 50; i++)
              {
                'id': '$i',
                'title': 'Song $i',
                'subtitle': '',
                'count': 1,
                'track': {..._track('$i', 'Album $n'), 'albumId': 'album-$n'},
              },
          ],
        };
      });
      addTearDown(() {
        player.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      final entry = LocalCollectionEntry.fromMap({
        'id': 'artist:aimer',
        'title': '',
        'subtitle': '',
        'count': 250,
      });
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 2532);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => ConnectedDevice(
            name: null,
            sample: false,
            child: PlayerScope(player: player, child: child!),
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openDeviceArtist(
                  context,
                  library: _Library(),
                  entry: entry,
                  bandNames: names,
                  settings: const RouteSettings(name: 'artist-test'),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump();
      final page = find.byType(ArtistPage);
      final context = tester.element(page);
      expect(ModalRoute.of(context)?.settings.name, 'artist-test');
      if (large) {
        final view = tester.widget<ArtistPage>(page);
        expect(view.totalTracks, 120000);
        expect(view.onAllTracks, isNotNull);
        expect(view.artist.tracks, hasLength(50));
        expect(view.loading, isFalse);
        expect(calls, [1]);
        return;
      }
      expect(calls, [1, 2, 3]);
      expect(tester.widget<ArtistPage>(page).artist.tracks, hasLength(50));
      expect(find.text('250'), findsOneWidget);
      if (close) {
        Navigator.pop(context);
        await tester.pumpAndSettle();
        gate.complete();
        await tester.pump();
        expect(calls, [1, 2, 3]);
        expect(page, findsNothing);
        return;
      }
      await tester.tap(find.text('Song 0'));
      await tester.pump();
      expect(player.selected, '0');
      expect(player.ids, hasLength(50));
      expect(player.cursor, {
        'kind': 'songs',
        'query': '',
        'parentKind': 'artist',
        'parentId': 'artist:aimer',
        'bandNames': ?names,
        'cursor': 2,
      });
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      scroll.jumpTo(90);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(tester.widget<ArtistPage>(page).artist.tracks, hasLength(50));
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(calls, [1, 2, 3, 2, 3, 4, 5]);
      final full = tester.widget<ArtistPage>(page);
      expect(full.artist.tracks, hasLength(250));
      expect(full.artist.albums, hasLength(5));
      expect(full.artist.tracks.last.id, '249');
      expect(full.loading, isFalse);
      expect(scroll.offset, 90);
      full.onPlayTrack!(23);
      expect(player.ids, hasLength(200));
      expect(player.cursor?['cursor'], 5);
      full.onPlayTrack!(244);
      expect(player.selected, '244');
      expect(player.cursor, isNull);
      await tester.tap(find.byIcon(Icons.search_rounded));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Song 249');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TrackTile, 'Song 249'), findsOneWidget);
    });
  }

  test('本机艺人读完全部分页，专辑对上 Room 专辑键', () async {
    final pages = <int>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('app.echo.platform/library'),
          (call) async {
            final args = call.arguments as Map;
            expect(call.method, 'collection');
            expect(args['parentKind'], 'artist');
            final page = args['page'] as int;
            pages.add(page);
            final rows = page == 1
                ? [_track('1', 'Sun'), _track('2', 'Sun')]
                : [_track('3', 'Duet', owner: 'Various')];
            return {
              'total': 3,
              'entries': [
                for (final row in rows)
                  {
                    'id': row['id'],
                    'title': row['title'],
                    'subtitle': '',
                    'count': 1,
                    'track': row,
                  },
              ],
            };
          },
        );
    final library = _Library();
    final artist = await loadDeviceArtist(
      library,
      LocalCollectionEntry.fromMap({
        'id': 'artist:aimer',
        'title': 'Aimer',
        'subtitle': '',
        'count': 3,
      }),
    );

    expect(pages, [1, 2]);
    expect(artist!.tracks.map((t) => t.id), ['1', '2', '3']);
    expect(artist.albums.map((a) => a.id), ['own', 'guest']);
    expect(library.queries, ['Aimer', 'q:Duet']);
  });

  test('没有专辑键的专辑按名字找回本机曲目', () async {
    final library = _AlbumLibrary();
    final tracks = await DeviceAlbumCatalog(
      library,
    ).loadAlbumTracks(DeviceAlbumCatalog.source, _unkeyed);
    expect(library.opened, ['guest']);
    expect(tracks.single.id, '3');
  });
}

final _unkeyed = Album(
  title: 'Duet',
  artist: 'Various',
  lead: Track(
    id: 'x',
    title: 'x',
    artist: 'Aimer',
    album: 'Duet',
    duration: Duration.zero,
    quality: const AudioQuality.lossless('FLAC'),
    cover: const CoverArt(0),
    indexKey: '#',
  ),
);

class _AlbumLibrary extends _Library {
  final opened = <String>[];

  @override
  Future<List<LocalMusicTrack>> albumTracks(String albumId) async {
    opened.add(albumId);
    return [LocalMusicTrack.fromMap(_track('3', 'Duet', owner: 'Various'))];
  }
}

class _ArtistPlayer extends PlayerController {
  List<String>? ids;
  String? selected;
  Map<String, Object?>? cursor;
  @override
  void play(
    Track track, {
    List<Track>? queue,
    int? startIndex,
    Duration from = Duration.zero,
    Map<String, Object?>? continuation,
  }) {
    ids = queue?.map((row) => row.id).toList();
    selected = ids![startIndex!];
    cursor = continuation;
  }
}
