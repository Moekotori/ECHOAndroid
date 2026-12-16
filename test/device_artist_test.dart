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
