import 'package:flutter/services.dart';

import 'local_music_models.dart';

enum LocalCollectionKind {
  songs,
  albums,
  artists,
  bands,
  folders,
  genres,
  playlists,
  liked,
  recent,
  added,
  frequent,
}

enum LocalCollectionParent { album, artist, folder, genre, playlist }

typedef LocalPlaylistMember = ({int id, int revision});

final class LocalCollectionEntry {
  LocalCollectionEntry.fromMap(Map<Object?, Object?> row)
    : id = row['id'] as String,
      title = row['title'] as String,
      subtitle = row['subtitle'] as String,
      count = row['count'] as int,
      coverId = row['coverId'] as String?,
      editable = row['editable'] == true,
      pinned = row['pinned'] == true,
      folder = row['folder'] as String? ?? '',
      member = switch ((row['memberId'], row['playlistRevision'])) {
        (final int id, final int revision) => (id: id, revision: revision),
        _ => null,
      },
      track = switch (row['track']) {
        final Map<Object?, Object?> track => LocalMusicTrack.fromMap(track),
        _ => null,
      };

  final String id, title, subtitle;
  final String? coverId;
  final int count;
  final bool editable, pinned;
  final String folder;
  final LocalMusicTrack? track;
  final LocalPlaylistMember? member;
}

/// A user playlist that can receive tracks, as offered by the add-to-playlist picker.
final class LocalPlaylistTarget {
  LocalPlaylistTarget.fromMap(Map<Object?, Object?> row)
    : id = row['id'] as String,
      title = row['title'] as String,
      count = row['count'] as int,
      contains = row['contains'] as int?,
      revision = row['revision'] as int?,
      coverId = row['coverId'] as String?;

  final String id, title;
  final int count;

  /// How many of the queried tracks the playlist already holds; null when unknown.
  final int? contains, revision;
  final String? coverId;
}

/// Outcome of adding several tracks: newly added, already present, and not addable.
typedef LocalPlaylistAddResult = ({int added, int present, int skipped});

final class LocalCollections {
  const LocalCollections();
  static final Stream<void> homeChanges = const EventChannel(
    'app.echo.platform/library/home',
  ).receiveBroadcastStream().map((_) {});
  static const _methods = MethodChannel('app.echo.platform/library');

  Future<bool> pinPlayback(String kind, String id, String label) async =>
      await _methods.invokeMethod<bool>('pinCollectionPlayback', {
        'kind': kind,
        'id': id,
        'label': label,
      }) ==
      true;

  Future<({int total, List<LocalCollectionEntry> entries})> page(
    LocalCollectionKind kind, {
    int page = 1,
    String query = '',
    LocalCollectionParent? parent,
    String? parentId,
    Map<String, Object?>? browse,
    String? groupSort,
    String? playlistScope,
    String? playlistFolder,
    bool descending = false,
    Map<String, Object?>? groupFilter,
    Map<String, List<String>>? bandGroups,
    List<String>? bandNames,
    List<String>? bandConflicts,
    String? afterArtist,
  }) async {
    final result = (await _methods
        .invokeMapMethod<Object?, Object?>('collection', {
          'kind': kind.name,
          'page': page,
          'query': query,
          'parentKind': parent?.name,
          'parentId': parentId,
          'collectionBrowse': ?browse,
          'groupSort': ?groupSort,
          'playlistScope': ?playlistScope,
          'playlistFolder': ?playlistFolder,
          if (descending) 'descending': true,
          'groupFilter': ?groupFilter,
          'bandGroups': ?bandGroups,
          'bandNames': ?bandNames,
          'bandConflicts': ?bandConflicts,
          'afterArtist': ?afterArtist,
        }))!;
    return (
      total: result['total'] as int,
      entries: (result['entries'] as List)
          .cast<Map<Object?, Object?>>()
          .map(LocalCollectionEntry.fromMap)
          .toList(),
    );
  }

  Future<Map<String, List<LocalMusicTrack>>> homeFeed() async {
    final result = (await _methods.invokeMapMethod<String, List>('homeFeed'))!;
    return result.map(
      (key, rows) => MapEntry(
        key,
        rows
            .cast<Map<Object?, Object?>>()
            .map(LocalMusicTrack.fromMap)
            .toList(),
      ),
    );
  }

  Future<List<LocalCollectionEntry>> pinnedPlaylists() async => [
    for (final row
        in await _methods.invokeListMethod<Map<Object?, Object?>>(
              'pinnedPlaylists',
            ) ??
            const [])
      LocalCollectionEntry.fromMap(row),
  ];

  Future<List<String>> folders() async =>
      await _methods.invokeListMethod<String>('playlistFolders') ?? const [];

  Future<List<String>> albumTracks(String id) async =>
      await _methods.invokeListMethod<String>('playlistAlbumTracks', {
        'albumId': id,
      }) ??
      const [];

  Future<List<LocalCollectionEntry>> containing(String track) async => [
    for (final item
        in await _methods.invokeListMethod<Map>('trackPlaylists', {
              'trackId': track,
            }) ??
            const <Map>[])
      LocalCollectionEntry.fromMap(item),
  ];

  Future<List<Map>> history() async =>
      await _methods.invokeListMethod<Map>('playlistHistory') ?? const [];

  Future<String?> restore(int event, {String? name}) =>
      _methods.invokeMethod<String>('collectionChange', {
        'action': 'restorePlaylist',
        'event': event,
        'name': ?name,
      });

  Future<bool> forget(int event) async =>
      await _methods.invokeMethod<bool>('collectionChange', {
        'action': 'forgetPlaylist',
        'event': event,
      }) ==
      true;

  Future<bool> organize(String id, {String? folder, bool? pinned}) async =>
      await _methods.invokeMethod<bool>('collectionChange', {
        'action': 'layout',
        'id': id,
        'folder': ?folder,
        'pinned': ?pinned,
      }) ==
      true;

  Future<String?> copyView(
    String id,
    String name,
    String query,
    Map<String, Object?>? browse,
  ) => _methods.invokeMethod<String>('collectionChange', {
    'action': 'copyView',
    'id': id,
    'name': name,
    'query': query,
    'browse': ?browse,
  });

  Future<Map<LocalPlaylistMember, String>> selection(
    String id,
    String query,
    Map<String, Object?>? browse,
  ) async {
    final rows = (await _methods.invokeMapMethod<String, Object?>(
      'playlistSelection',
      {'id': id, 'query': query, 'browse': ?browse},
    ))!;
    final members = (rows['memberIds'] as List).cast<int>();
    final ids = (rows['trackIds'] as List).cast<String>();
    final revision = rows['revision'] as int;
    return {
      for (final (i, key) in members.indexed)
        (id: key, revision: revision): ids[i],
    };
  }

  Future<int> transfer(
    String id,
    List<LocalPlaylistMember> members, {
    String? target,
    String? name,
  }) async {
    if (members.isEmpty ||
        members.any((m) => m.revision != members.first.revision)) {
      return 0;
    }
    return await _methods.invokeMethod<int>('collectionChange', {
          'action': 'transfer',
          'id': id,
          'target': ?target,
          'name': ?name,
          'memberIds': [for (final m in members) m.id],
          'revision': members.first.revision,
        }) ??
        0;
  }

  Future<String?> copyPlaylist(String id, String name) =>
      _methods.invokeMethod<String>('copyPlaylist', {'id': id, 'name': name});

  Future<Uint8List?> artwork(String id, int size) =>
      _methods.invokeMethod<Uint8List>('artwork', {'id': id, 'size': size});

  Future<bool?> isAlbumFavorite(String id) =>
      _methods.invokeMethod<bool>('isAlbumFavorite', {'albumId': id});

  Future<void> setAlbumFavorite(String id, bool favorite) =>
      _methods.invokeMethod<void>('setAlbumFavorite', {
        'albumId': id,
        'favorite': favorite,
      });

  Future<bool> isFavorite(String trackId) async =>
      await _methods.invokeMethod<bool>('isFavorite', {'trackId': trackId}) ==
      true;

  Future<bool> toggleFavorite(String trackId) async =>
      (await _change<bool>('toggleFavorite', trackId: trackId))!;

  Future<String?> create(String name) => _change('create', name: name);
  Future<bool> rename(String id, String name) async =>
      await _change<bool>('rename', id: id, name: name) == true;
  Future<bool> delete(String id) async =>
      await _change<bool>('delete', id: id) == true;
  Future<bool> add(String id, String trackId) async =>
      await _change<bool>('add', id: id, trackId: trackId) == true;
  Future<bool> remove(String id, String trackId) async =>
      await _change<bool>('remove', id: id, trackId: trackId) == true;

  Future<List<String>> playlistQueueTracks(List<String> ids) async =>
      (await _methods.invokeListMethod<String>('playlistQueueTracks', {
        'trackIds': ids,
      }))!;

  Future<LocalPlaylistAddResult> saveQueue(
    List<String> tracks, {
    String? id,
    String? name,
  }) async {
    final result = (await _methods.invokeMapMethod<String, int>(
      'collectionChange',
      {'action': 'saveQueue', 'trackIds': tracks, 'id': ?id, 'name': ?name},
    ))!;
    return (added: result['added']!, present: 0, skipped: result['skipped']!);
  }

  Future<LocalPlaylistAddResult> addFavorites(List<String> ids) async {
    final result = (await _methods.invokeMapMethod<String, int>(
      'collectionChange',
      {'action': 'addFavorites', 'trackIds': ids},
    ))!;
    return (
      added: result['added']!,
      present: result['present']!,
      skipped: result['skipped']!,
    );
  }

  Future<LocalPlaylistAddResult> createWithTracks(
    String name,
    List<String> trackIds,
  ) async {
    final result = (await _methods.invokeMapMethod<String, int>(
      'collectionChange',
      {'action': 'createWithTracks', 'name': name, 'trackIds': trackIds},
    ))!;
    return (
      added: result['added']!,
      present: 0,
      skipped: result['skipped'] ?? 0,
    );
  }

  /// Appends [trackIds] in order; tracks already in the playlist are kept once.
  Future<LocalPlaylistAddResult> addAll(
    String id,
    List<String> trackIds,
  ) async {
    final result = (await _methods.invokeMapMethod<String, int>(
      'collectionChange',
      {'action': 'addMany', 'id': id, 'trackIds': trackIds},
    ))!;
    return (
      added: result['added'] ?? 0,
      present: result['present'] ?? 0,
      skipped: result['skipped'] ?? 0,
    );
  }

  /// Removes displayed playlist entries in one write.
  Future<int> removeMembers(
    String id,
    List<LocalPlaylistMember> members,
  ) async {
    if (members.isEmpty) return 0;
    final revision = members.first.revision;
    if (members.any((member) => member.revision != revision)) return 0;
    return await _methods.invokeMethod<int>('collectionChange', {
          'action': 'removeMembers',
          'id': id,
          'memberIds': members.map((member) => member.id).toList(),
          'revision': revision,
        }) ??
        0;
  }

  /// The subset of [trackIds] that playlist [id] already holds.
  Future<Set<String>> contained(String id, List<String> trackIds) async => {
    ...?await _methods.invokeListMethod<String>('playlistContains', {
      'id': id,
      'trackIds': trackIds,
    }),
  };

  /// Editable playlists, most recently changed first, with membership of [trackIds].
  Future<List<LocalPlaylistTarget>> targets(
    List<String> trackIds, {
    String query = '',
    int offset = 0,
    String? exclude,
  }) async => [
    for (final row in (await _methods.invokeListMethod<Map<Object?, Object?>>(
      'playlistTargets',
      {
        'trackIds': trackIds,
        if (query.isNotEmpty) 'query': query,
        if (offset != 0) 'offset': offset,
        'exclude': ?exclude,
      },
    ))!)
      LocalPlaylistTarget.fromMap(row),
  ];

  Future<int?> moveMember(
    String id,
    int memberId,
    int anchorId,
    int revision,
  ) => _methods.invokeMethod<int>('collectionChange', {
    'action': 'moveMember',
    'id': id,
    'memberId': memberId,
    'anchorId': anchorId,
    'revision': revision,
  });

  Future<bool> moveFileMember(
    String id,
    String trackId,
    String anchorId,
  ) async =>
      await _methods.invokeMethod<bool>('collectionChange', {
        'action': 'moveFileMember',
        'id': id,
        'trackId': trackId,
        'anchorId': anchorId,
      }) ==
      true;

  Future<T?> _change<T>(
    String action, {
    String? id,
    String? name,
    String? trackId,
  }) => _methods.invokeMethod<T>('collectionChange', {
    'action': action,
    'id': ?id,
    'name': ?name,
    'trackId': ?trackId,
  });
}
