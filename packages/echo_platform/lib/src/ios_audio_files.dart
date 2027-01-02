import 'package:flutter/services.dart';

class IosAudioFiles {
  const IosAudioFiles();

  static const _methods = MethodChannel('app.echo.platform/ios-audio-files');
  static const _open = EventChannel('app.echo.platform/ios-audio-files/open');
  Stream<({String id, int count})> get incomingDocuments =>
      _open.receiveBroadcastStream().map((value) {
        final row = value as Map;
        return (id: row['id'] as String, count: row['count'] as int);
      });

  Future<List<String>> resolveDocuments(
    String id, {
    required bool accept,
  }) async =>
      await _methods.invokeListMethod<String>('resolveDocuments', {
        'id': id,
        'accept': accept,
      }) ??
      const [];
  static const _events = EventChannel(
    'app.echo.platform/ios-audio-files/state',
  );

  Stream<Map<Object?, Object?>> get states {
    Map<Object?, Object?> catalog = const {};
    return _events.receiveBroadcastStream().map((event) {
      final update = event as Map<Object?, Object?>;
      // Merge before dispatching to widgets, which may skip rebuilds between events.
      catalog = update.containsKey('tracks') ? update : {...catalog, ...update};
      return catalog;
    });
  }

  Future<bool> supported() async {
    try {
      return await _methods.invokeMethod<bool>('supported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<Map<Object?, Object?>> catalog() async =>
      await _methods.invokeMapMethod<Object?, Object?>('catalog') ?? const {};

  Future<int?> importFiles() => _methods.invokeMethod<int>('importFiles');
  Future<int?> importFolder() => _methods.invokeMethod<int>('importFolder');
  Future<int?> relinkFile(String id) =>
      _methods.invokeMethod<int>('relinkFile', {'id': id});
  Future<String?> lyrics(String id) =>
      _methods.invokeMethod<String>('lyrics', {'id': id});
  Future<String?> sidecarLyrics(String id) =>
      _methods.invokeMethod<String>('sidecarLyrics', {'id': id});
  Future<String?> selectedLyrics(String id) =>
      _methods.invokeMethod<String>('selectedLyrics', {'id': id});
  Future<Map> lyricsDocuments(String id) async =>
      await _methods.invokeMethod<Map>('lyricsDocuments', {'id': id}) ??
      const {};
  Future<bool> importLyrics(String id, {bool whole = false}) async =>
      await _methods.invokeMethod<bool>('importLyrics', {
        'id': id,
        if (whole) 'whole': true,
      }) ??
      false;
  Future<void> clearLyricsSelection(String id) =>
      _methods.invokeMethod<void>('clearLyricsSelection', {'id': id});
  Future<void> play(String id) =>
      _methods.invokeMethod<void>('play', {'id': id});
  Future<void> favorite(String id, bool value) =>
      _methods.invokeMethod<void>('favorite', {'id': id, 'value': value});

  Future<void> replaceFavorites({
    required List<String> expectedIds,
    required List<String> trackIds,
  }) => _methods.invokeMethod<void>('replaceFavorites', {
    'expectedIds': expectedIds,
    'trackIds': trackIds,
  });

  Future<String?> createPlaylist(String name) =>
      _methods.invokeMethod<String>('createPlaylist', {'name': name});

  Future<void> editPlaylist(
    String id,
    String trackId, {
    required bool add,
    int? position,
  }) => _methods.invokeMethod<void>('editPlaylist', {
    'id': id,
    'trackId': trackId,
    'add': add,
    'position': ?position,
  });

  Future<String?> replacePlaylist({
    String? id,
    String? name,
    required List<String> trackIds,
    List<String>? expectedIds,
    String? expectedName,
    String? syncKey,
    int? queueRevision,
  }) => _methods.invokeMethod<String>('replacePlaylist', {
    'id': ?id,
    'name': ?name,
    'trackIds': trackIds,
    'expectedIds': ?expectedIds,
    'expectedName': ?expectedName,
    'syncKey': ?syncKey,
    'queueRevision': ?queueRevision,
  });

  Future<bool> deletePlaylist(
    String id, {
    List<String>? expectedIds,
    String? expectedName,
  }) async =>
      await _methods.invokeMethod<bool>('deletePlaylist', {
        'id': id,
        'expectedIds': ?expectedIds,
        'expectedName': ?expectedName,
      }) ==
      true;

  Future<Map<String, String>?> pickPlaylist() =>
      _methods.invokeMapMethod<String, String>('pickPlaylist');
  Future<bool> exportPlaylist(String id) async =>
      await _methods.invokeMethod<bool>('exportPlaylist', {'id': id}) == true;

  Future<void> toggle() => _methods.invokeMethod<void>('toggle');
  Future<void> seek(int ms) => _methods.invokeMethod<void>('seek', {'ms': ms});
  Future<void> skip(int delta) =>
      _methods.invokeMethod<void>('skip', {'delta': delta});
}
