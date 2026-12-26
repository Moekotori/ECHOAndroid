import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cloud_library.dart';

enum NavidromeView {
  tracks,
  albums,
  artists,
  genres,
  playlists,
  favorites,
  albumTracks,
  artistAlbums,
  genreTracks,
  playlistTracks,
  favoriteAlbums,
  favoriteArtists,
  offline,
  offlineGroup,
}

enum NavidromeAccountView { queue, bookmarks, radio, reports }

enum NavidromeSort { alphabeticalByName, newest, recent, frequent }

typedef NavidromeOfflinePolicy = ({bool wifiOnly, bool favorites});

class NavidromeRow {
  const NavidromeRow({
    required this.key,
    required this.name,
    this.artist = '',
    this.coverKey,
    this.year = 0,
    this.songCount = 0,
    this.albumCount = 0,
    this.song,
    this.starred = false,
    this.index = 0,
    this.suffix = '',
    this.bitRate = 0,
    this.sampleRate = 0,
    this.rating = 0,
    this.position = 0,
    this.owner = '',
    this.readOnly = false,
    this.comment = '',
    this.public = false,
    this.stream = '',
    this.homepage = '',
    this.state = '',
    this.kind = '',
    this.remoteKey = '',
    this.readyCount = 0,
  });

  factory NavidromeRow.fromMap(Map<Object?, Object?> row) => NavidromeRow(
    key: row['key'] as String,
    name: row['name'] as String,
    artist: row['artist'] as String? ?? '',
    coverKey: row['coverKey'] as String?,
    year: row['year'] as int? ?? 0,
    songCount: row['songCount'] as int? ?? 0,
    albumCount: row['albumCount'] as int? ?? 0,
    song: row['id'] == null ? null : CloudEntry.fromMap(row),
    starred: row['starred'] == true,
    index: row['index'] as int? ?? 0,
    suffix: row['suffix'] as String? ?? '',
    bitRate: row['bitRate'] as int? ?? 0,
    sampleRate: row['sampleRate'] as int? ?? 0,
    rating: row['rating'] as int? ?? 0,
    position: row['position'] as int? ?? 0,
    owner: row['owner'] as String? ?? '',
    readOnly: row['readOnly'] == true,
    comment: row['comment'] as String? ?? '',
    public: row['public'] == true,
    stream: row['stream'] as String? ?? '',
    homepage: row['homepage'] as String? ?? '',
    state: row['state'] as String? ?? '',
    kind: row['kind'] as String? ?? '',
    remoteKey: row['remoteKey'] as String? ?? '',
    readyCount: row['readyCount'] as int? ?? 0,
  );

  final String key,
      name,
      artist,
      suffix,
      owner,
      comment,
      stream,
      homepage,
      state;
  final String kind, remoteKey;
  final int readyCount;
  final String? coverKey;
  final int year,
      songCount,
      albumCount,
      index,
      bitRate,
      sampleRate,
      rating,
      position;
  final CloudEntry? song;
  final bool starred, public, readOnly;
}

class NavidromePageData {
  const NavidromePageData(
    this.entries, [
    this.nextOffset,
    this.playlist,
    this.revision,
    this.movable = false,
  ]);

  final List<NavidromeRow> entries;
  final int? nextOffset;
  final NavidromeRow? playlist;
  final String? revision;
  final bool movable;
}

class NavidromeLyricsData {
  const NavidromeLyricsData({this.structured = const [], this.text});

  final List<String> structured;
  final String? text;
}

class NavidromeAccountData {
  const NavidromeAccountData(
    this.rows,
    this.position,
    this.index,
    this.next, [
    this.revision,
  ]);
  final String? revision;
  final List<NavidromeRow> rows;
  final Duration position;
  final int index;
  final int? next;
}

enum NavidromeChange {
  star,
  unstar,
  createPlaylist,
  renamePlaylist,
  deletePlaylist,
  addSong,
  removeSong,
  moveSong,
  rate,
  saveBookmark,
  deleteBookmark,
  saveRadio,
  deleteRadio,
}

class NavidromeLibrary {
  const NavidromeLibrary();

  static const playbackQueueLimit = 1000;

  static NavidromeLibrary? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? const NavidromeLibrary()
      : null;
  static const _methods = MethodChannel('app.echo.platform/cloud');

  Future<void> login({
    required String address,
    required String username,
    required String password,
    required bool save,
    bool apiKey = false,
  }) => _methods.invokeMethod<void>(save ? 'saveNavidrome' : 'testNavidrome', {
    'address': address,
    'username': username,
    'password': password,
    'apiKey': apiKey,
  });

  Future<List<NavidromeRow>> folders(String sourceId) async => [
    for (final row
        in await _methods.invokeListMethod<Map<Object?, Object?>>(
              'navidromeFolders',
              {'id': sourceId},
            ) ??
            [])
      NavidromeRow.fromMap(row),
  ];

  Future<NavidromePageData> page(
    String sourceId,
    NavidromeView view, {
    String? key,
    String? folder,
    String query = '',
    int offset = 0,
    NavidromeSort sort = NavidromeSort.alphabeticalByName,
    int? queueIndex,
  }) async {
    final value = (await _methods
        .invokeMapMethod<Object?, Object?>('navidromePage', {
          'id': sourceId,
          'view': view.name,
          'key': key,
          'folder': folder,
          'query': query,
          'offset': offset,
          'sort': sort.name,
          'queueIndex': ?queueIndex,
        }))!;
    return NavidromePageData(
      [
        for (final row in value['entries'] as List)
          NavidromeRow.fromMap(row as Map),
      ],
      value['next'] as int?,
      value['playlist'] is Map
          ? NavidromeRow.fromMap(value['playlist'] as Map)
          : null,
      value['revision'] as String?,
      value['movable'] == true,
    );
  }

  Future<String?> change(
    String sourceId,
    NavidromeChange action, {
    String? key,
    String? name,
    String? song,
    int? index,
    String? kind,
    int? rating,
    int? position,
    String? comment,
    bool? public,
    String? stream,
    String? homepage,
    int? destination,
    String? editRevision,
  }) => _methods.invokeMethod<String>('navidromeChange', {
    'id': sourceId,
    'action': action.name,
    'key': key,
    'name': name,
    'song': song,
    'index': index,
    'kind': kind,
    'rating': rating,
    'position': position,
    'comment': comment,
    'public': public,
    'stream': stream,
    'homepage': homepage,
    'destination': destination,
    'editRevision': editRevision,
  });

  Future<NavidromeAccountData> account(
    String source,
    NavidromeAccountView view, {
    int offset = 0,
  }) async {
    final result = (await _methods.invokeMapMethod<Object?, Object?>(
      'navidromeAccount',
      {'id': source, 'view': view.name, 'offset': offset},
    ))!;
    return NavidromeAccountData(
      [
        for (final row in result['entries'] as List)
          NavidromeRow.fromMap(row as Map),
      ],
      Duration(milliseconds: result['position'] as int),
      result['index'] as int,
      result['next'] as int?,
      result['revision'] as String?,
    );
  }

  Future<void> savePlayingQueue(String source, {required String revision}) =>
      const MethodChannel('app.echo.platform/playback').invokeMethod<void>(
        'saveNavidromeQueue',
        {'sourceId': source, 'revision': revision},
      );

  Future<void> resolveReport(String source, String key, bool retry) =>
      _methods.invokeMethod<void>('navidromeResolveReport', {
        'id': source,
        'key': key,
        'retry': retry,
      });

  Future<void> offline(String source, String key, bool download) =>
      _methods.invokeMethod<void>('navidromeOffline', {
        'id': source,
        'key': key,
        'download': download,
      });

  Future<String?> offlineLocation(String source, {String? command}) =>
      _methods.invokeMethod<String>('navidromeOfflineLocation', {
        'id': source,
        'command': command,
      });

  Future<NavidromeOfflinePolicy> offlinePolicy(
    String source, {
    NavidromeOfflinePolicy? policy,
  }) async {
    final data = (await _methods.invokeMapMethod<String, bool>(
      'navidromeOfflinePolicy',
      {
        'id': source,
        if (policy != null) ...{
          'wifiOnly': policy.wifiOnly,
          'favorites': policy.favorites,
        },
      },
    ))!;
    return (
      wifiOnly: data['wifiOnly'] == true,
      favorites: data['favorites'] == true,
    );
  }

  Future<List<NavidromeRow>> offlineQueue(
    String source,
    String group,
    int offset,
  ) async => (await offlineQueuePage(source, group, offset)).entries;

  Future<NavidromePageData> offlineQueuePage(
    String source,
    String group,
    int offset,
  ) async {
    final value = (await _methods
        .invokeMapMethod<Object?, Object?>('navidromePage', {
          'id': source,
          'view': NavidromeView.offlineGroup.name,
          'key': group,
          'offset': offset,
          'queue': true,
        }))!;
    return NavidromePageData([
      for (final row in value['entries'] as List)
        NavidromeRow.fromMap(row as Map),
    ], value['next'] as int?);
  }

  Future<({int ready, int total})> downloadOfflineGroup(
    String source,
    String kind,
    String key,
    String title,
  ) async {
    final result = (await _methods.invokeMapMethod<Object?, Object?>(
      'navidromeOfflineGroup',
      {
        'id': source,
        'command': 'download',
        'kind': kind,
        'key': key,
        'title': title,
      },
    ))!;
    return (ready: result['ready'] as int, total: result['total'] as int);
  }

  Future<void> removeOfflineGroup(String source, String token) =>
      _methods.invokeMethod<void>('navidromeOfflineGroup', {
        'id': source,
        'command': 'remove',
        'key': token,
      });

  Future<void> authorizeZConnect({
    required String address,
    required String title,
    required String done,
    required String cancel,
  }) => _methods.invokeMethod<void>('navidromeZConnect', {
    'address': address,
    'title': title,
    'done': done,
    'cancel': cancel,
  });

  Future<NavidromeLyricsData> lyrics(
    CloudResource resource, {
    required String artist,
    required String title,
  }) async {
    final value = (await _methods.invokeMapMethod<Object?, Object?>(
      'navidromeLyrics',
      {
        'id': resource.sourceId,
        'key': resource.key,
        'artist': artist,
        'title': title,
      },
    ))!;
    return NavidromeLyricsData(
      structured: (value['structured'] as List?)?.cast<String>() ?? const [],
      text: value['text'] as String?,
    );
  }

  Future<Uint8List?> artwork(CloudResource resource, int size) =>
      _methods.invokeMethod<Uint8List>('navidromeArtwork', {
        'id': resource.sourceId,
        'key': resource.key,
        'size': size,
      });

  Future<void> settings(
    String sourceId, {
    required int bitRate,
    required bool scrobble,
  }) => _methods.invokeMethod<void>('navidromeSettings', {
    'id': sourceId,
    'bitRate': bitRate,
    'scrobble': scrobble,
  });
}
