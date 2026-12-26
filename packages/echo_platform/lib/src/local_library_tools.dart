import 'package:flutter/services.dart';

typedef LibraryToolRow = Map<Object?, Object?>;

final class LocalLibraryTools {
  const LocalLibraryTools();
  static const _channel = MethodChannel('app.echo.platform/library');

  Future<List<LibraryToolRow>> _rows(
    String method, [
    Map<String, Object?>? args,
  ]) async => (await _channel.invokeListMethod<Object?>(
    method,
    args,
  ))!.cast<LibraryToolRow>();

  Future<List<LibraryToolRow>> moments(
    String query, {
    int offset = 0,
    int limit = 30,
  }) => _rows('searchMoments', {
    'query': query,
    'offset': offset,
    'limit': limit,
  });

  Future<List<LibraryToolRow>> hiddenTracks(int offset) =>
      _rows('hiddenTracks', {'offset': offset});

  Future<int> hideTrack(String id) async =>
      (await _channel.invokeMethod<int>('hideTrack', {'id': id}))!;

  Future<int> restoreHidden(String id) async =>
      (await _channel.invokeMethod<int>('restoreHiddenTrack', {'id': id}))!;

  Future<int> restoreAllHidden() async =>
      (await _channel.invokeMethod<int>('restoreAllHiddenTracks'))!;

  Future<int?> rating(String id) =>
      _channel.invokeMethod<int>('trackRating', {'id': id});

  Future<int> setRating(String id, int? value) async => (await _channel
      .invokeMethod<int>('setTrackRating', {'id': id, 'rating': value}))!;

  Future<List<String>> searchHistory({
    String? record,
    String? remove,
    bool clear = false,
  }) async =>
      await _channel.invokeListMethod<String>('searchHistory', {
        'record': ?record,
        'remove': ?remove,
        if (clear) 'clear': true,
      }) ??
      const [];

  Future<List<LibraryToolRow>> bookmarks(String trackId, int offset) =>
      _rows('trackBookmarks', {'id': trackId, 'offset': offset});

  Future<void> editBookmark(
    String trackId,
    int positionMs, {
    LibraryToolRow? existing,
    String? label,
  }) => _channel.invokeMethod<void>('editTrackBookmark', {
    'id': trackId,
    'positionMs': positionMs,
    'bookmarkId': ?existing?['id'],
    'expectedLabel': ?existing?['label'],
    'label': ?label,
  });

  Future<List<LibraryToolRow>> clips(String trackId) =>
      _rows('trackClips', {'id': trackId});

  Future<void> saveClip(String trackId, String label, int startMs, int endMs) =>
      _channel.invokeMethod<void>('saveTrackClip', {
        'id': trackId,
        'label': label,
        'startMs': startMs,
        'endMs': endMs,
      });

  Future<void> deleteClip(String id) =>
      _channel.invokeMethod<void>('deleteTrackClip', {'id': id});

  Future<List<LibraryToolRow>> inspect({String? playlistId}) =>
      _rows('inspectFiles', {'playlistId': ?playlistId});
  Future<bool> removeMissingPlaylistTrack(String playlistId, String id) async =>
      await _channel.invokeMethod<bool>('removeMissingPlaylistTrack', {
        'playlistId': playlistId,
        'id': id,
      }) ==
      true;
  Future<bool> repairDocument(String id) async =>
      await _channel.invokeMethod<bool>('repairDocument', {'id': id}) == true;
  Future<LibraryToolRow?> previewFolderRepair(String oldFolder) =>
      _channel.invokeMapMethod<Object?, Object?>('previewFolderRepair', {
        'oldFolder': oldFolder,
      });
  Future<int> applyFolderRepair(String token) async => (await _channel
      .invokeMethod<int>('applyFolderRepair', {'token': token}))!;
  Future<void> repair(String id, String candidate) => _channel
      .invokeMethod<void>('repairTrack', {'id': id, 'candidate': candidate});
  Future<List<LibraryToolRow>> versions(String id) =>
      _rows('trackVersions', {'id': id});
  Future<void> prefer(String id, String? candidate) => _channel
      .invokeMethod<void>('preferVersion', {'id': id, 'candidate': candidate});
  Future<String?> createFiles(String name, bool folder, {String? id}) =>
      _channel.invokeMethod<String>('createFilePlaylist', {
        'name': name,
        'folder': folder,
        'id': ?id,
      });
  Future<Map<String, Object?>?> smartRule(String id) => _channel
      .invokeMapMethod<String, Object?>('smartPlaylistRule', {'id': id});
  Future<bool> pinSmartPlaylist(String id, bool pinned) async =>
      await _channel.invokeMethod<bool>('pinSmartPlaylist', {
        'id': id,
        'pinned': pinned,
      }) ==
      true;
  Future<String?> createRule(Map<String, Object?> rule) =>
      _channel.invokeMethod<String>('saveSmartPlaylist', rule);
  Future<List<LibraryToolRow>> review(int session, int offset) =>
      _rows('reviewM3u', {'session': session, 'offset': offset});
  Future<({int matched, int duplicates})> correct(
    int session,
    int index,
    String? id,
  ) async {
    final result = await _channel.invokeMethod<Object>('correctM3u', {
      'session': session,
      'index': index,
      'candidate': id,
    });
    if (result is int) return (matched: result, duplicates: 0);
    final counts = result as Map;
    return (
      matched: counts['matched'] as int,
      duplicates: counts['duplicates'] as int,
    );
  }
}
