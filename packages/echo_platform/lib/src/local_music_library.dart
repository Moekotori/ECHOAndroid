import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'local_music_models.dart';
import 'local_track_lyrics.dart';
import 'local_track_tags.dart';

/// Direct offsets keep the last track reachable without decoding an entire album.
abstract interface class LocalAlbumTrackPages {
  Future<({LocalTrackPage page, Duration duration})> albumTrackPage(
    String albumId, {
    required int offset,
    required int limit,
  });
}

/// Local scanning and catalog access. Platform implementations own media grants.
abstract interface class LocalMusicLibrary {
  /// App assembly can inject a sample library on hosts without a native implementation.
  static LocalMusicLibrary? get device =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? _AndroidLocalMusicLibrary.instance
      : null;

  /// Broadcasts native scan status. Use [latestScan] when joining an active subscription.
  Stream<LocalScanSnapshot> get scanProgress;

  Future<LocalScanSnapshot> latestScan();
  Future<LocalScanSnapshot?> lastManualScan();
  Future<bool> hasAudioAccess();
  Future<bool> requestAudioAccess();

  /// Requests and persists a directory grant. Returns null when the picker is dismissed.
  Future<LocalMusicFolder?> chooseFolder();
  Future<List<LocalMusicFolder>> folders();

  /// Removes a folder from the scan list. Previously indexed tracks stay in the catalog.
  Future<void> forgetFolder(String folderId);

  /// Scans registered folders, or MediaStore when none are registered.
  /// Returns null when the user declines the system audio permission.
  Future<LocalScanSnapshot?> scanLibrary();

  /// Starts a MediaStore scan, or scans one registered folder if [folderId] is supplied.
  /// Use the returned snapshot's ID to follow or cancel this run.
  Future<LocalScanSnapshot> startScan({
    String? folderId,
    bool forceMetadataRead = false,
  });

  Future<bool> cancelScan(String scanId);

  /// Sorted and filtered page. Restart at offset zero after a scan reaches a terminal state.
  Future<LocalTrackPage> tracks({
    String query = '',
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 50,
  });

  /// Albums sorted by title. [albumArtist] limits the page to one exact album artist.
  Future<LocalAlbumPage> albums({
    String query = '',
    String? albumArtist,
    String sort = 'album',
    bool descending = false,
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 60,
  });

  /// An album's tracks by disc and track number, capped at 1000.
  Future<List<LocalMusicTrack>> albumTracks(String albumId);

  /// Details for a single indexed track, including tags and file size.
  Future<LocalMusicTrack?> readTrackDetails(String trackId);

  /// Reads one indexed local entry. Returns null if the entry no longer exists.
  Future<LocalTrackTags?> readTrackTags(String trackId);

  /// Embedded lyrics and matching files beside the audio or in `lyrics/`.
  Future<LocalTrackLyrics> readTrackLyrics(String trackId);

  /// Reads a file listed by [readTrackLyrics], including the decoded source text.
  Future<LocalLyricsDocument> readLyricsFile(String trackId, String path);

  /// Opens Android's document picker. Cancellation returns null.
  Future<LocalLyricsDocument?> chooseLyricsFile();

  /// Parses a draft without changing the audio file or its lyrics files.
  Future<LocalLyricsPreview> previewLyrics(String text, {String? fileName});

  /// Writes supplied fields to the file and updates the catalog. Omitted fields
  /// are retained. An empty optional string or a zero number clears its tag.
  /// Artwork bytes replace the cover. [removeArtwork] removes embedded artwork.
  /// [extraTags] writes named text values. An empty list removes that tag.
  /// Title and artist must be nonblank.
  /// Android may open a system consent prompt during this call.
  Future<void> saveTrackTags(
    String trackId, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? genre,
    String? composer,
    int? trackNumber,
    int? discNumber,
    int? year,
    String? lyrics,
    Uint8List? artworkBytes,
    bool removeArtwork = false,
    Map<String, List<String>>? extraTags,
  });
}

extension LocalScanState on LocalMusicLibrary {
  /// The run already received by another page on this engine, if any.
  /// Subscribe first so a new event cannot slip between the read and the listener.
  LocalScanSnapshot? get activeScan => switch (this) {
    _AndroidLocalMusicLibrary library => library._running,
    _ => null,
  };
}

/// Windows for search lists that only need to know whether more rows exist.
extension LocalMusicSearch on LocalMusicLibrary {
  bool get supportsLyricSearch => this is _AndroidLocalMusicLibrary;

  /// 只取消滚动经过的窗口，播放、扫描和用户主动定位不共用取消信号。
  Future<LocalTrackPage> visibleTrackWindow({
    required String query,
    required Map<String, Object?> browse,
    int? knownCount,
    required int offset,
    required int limit,
    required Future<void> abort,
  }) async {
    if (this is! _AndroidLocalMusicLibrary) {
      return tracks(query: query, browse: browse, offset: offset, limit: limit);
    }
    return LocalTrackPage.fromMap(
      await _searchWindow(
        'tracks',
        query,
        offset,
        limit,
        abort,
        browse: browse,
        knownCount: knownCount,
      ),
    );
  }

  /// Zero-based position under the same ordering as tracks. -1 means absent.
  /// Hosts without a locator return null so the caller can use regular pages.
  Future<int?> trackIndex(
    String trackId, {
    required String query,
    required Map<String, Object?> browse,
  }) async {
    if (this is! _AndroidLocalMusicLibrary) return null;
    try {
      return await _AndroidLocalMusicLibrary._methods.invokeMethod<int>(
        'trackIndex',
        {'trackId': trackId, 'query': query, 'browse': browse},
      );
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> awaitLyricIndex() =>
      _AndroidLocalMusicLibrary._methods.invokeMethod<void>('awaitLyricIndex');

  Future<({List<LocalLyricHit> rows, int? next, bool indexing})> searchLyrics(
    String query, {
    required int offset,
    required int limit,
    required Future<void> abort,
  }) async {
    if (!supportsLyricSearch) {
      return (rows: <LocalLyricHit>[], next: null, indexing: false);
    }
    final result = await _searchWindow(
      'searchLyricWindow',
      query,
      offset,
      limit,
      abort,
    );
    return (
      indexing: result['indexing'] == true,
      rows: (result['rows'] as List)
          .cast<Map<Object?, Object?>>()
          .map(LocalLyricHit.fromMap)
          .toList(),
      next: result['next'] as int?,
    );
  }

  Future<({List<LocalMusicTrack> rows, int? next})> searchTracks(
    String query, {
    required int offset,
    required int limit,
    required Future<void> abort,
  }) async {
    final library = this;
    final page = library is _AndroidLocalMusicLibrary
        ? LocalTrackPage.fromMap(
            await _searchWindow(
              'searchTrackWindow',
              query,
              offset,
              limit,
              abort,
            ),
          )
        : await library.tracks(
            query: query,
            offset: offset,
            limit: limit,
            browse: const {'sort': 'Title'},
          );
    return (rows: page.tracks, next: page.nextOffset);
  }

  Future<({List<LocalMusicAlbum> rows, int? next})> searchAlbums(
    String query, {
    required int offset,
    required int limit,
    required Future<void> abort,
  }) async {
    final library = this;
    final page = library is _AndroidLocalMusicLibrary
        ? LocalAlbumPage.fromMap(
            await _searchWindow(
              'searchAlbumWindow',
              query,
              offset,
              limit,
              abort,
            ),
          )
        : await library.albums(query: query, offset: offset, limit: limit);
    return (rows: page.albums, next: page.nextOffset);
  }

  static int _requestId = 0;

  static Future<Map<Object?, Object?>> _searchWindow(
    String method,
    String query,
    int offset,
    int limit,
    Future<void> abort, {
    Map<String, Object?>? browse,
    int? knownCount,
  }) async {
    final id = ++_requestId;
    var pending = true;
    abort.then<void>((_) {
      if (pending) {
        _AndroidLocalMusicLibrary._methods.invokeMethod<void>(
          'cancelSearchWindow',
          {'id': id},
        ).ignore();
      }
    });
    try {
      final result = await _AndroidLocalMusicLibrary._methods
          .invokeMapMethod<Object?, Object?>(method, {
            'id': id,
            'query': query,
            'browse': ?browse,
            'knownCount': ?knownCount,
            'offset': offset,
            'limit': limit,
          });
      if (result == null) throw PlatformException(code: 'searchCancelled');
      return result;
    } finally {
      pending = false;
    }
  }
}

final class _AndroidLocalMusicLibrary
    implements LocalMusicLibrary, LocalAlbumTrackPages {
  static final instance = _AndroidLocalMusicLibrary();
  static const _methods = MethodChannel('app.echo.platform/library');
  static const _events = EventChannel('app.echo.platform/library/progress');

  // StateFlow only replays to the first EventChannel subscriber. Remember its
  // active run while the channel is attached, never across a gap in listeners.
  LocalScanSnapshot? _running;
  StreamSubscription<LocalScanSnapshot>? _nativeScans;
  late final _progress = StreamController<LocalScanSnapshot>.broadcast(
    onListen: _attachScans,
    onCancel: _detachScans,
  );

  void _attachScans() {
    _nativeScans = _events
        .receiveBroadcastStream()
        .map(
          (event) => LocalScanSnapshot.fromMap(event as Map<Object?, Object?>),
        )
        .listen((scan) {
          _running = scan.isScanning ? scan : null;
          _progress.add(scan);
        }, onError: _progress.addError);
  }

  void _detachScans() {
    _running = null;
    unawaited(_nativeScans?.cancel());
    _nativeScans = null;
  }

  @override
  Stream<LocalScanSnapshot> get scanProgress => _progress.stream;

  @override
  Future<LocalScanSnapshot> latestScan() async {
    final value = await _methods.invokeMapMethod<Object?, Object?>(
      'latestScan',
    );
    return value == null
        ? const LocalScanSnapshot(phase: LocalScanPhase.idle)
        : LocalScanSnapshot.fromMap(value);
  }

  @override
  Future<LocalScanSnapshot?> lastManualScan() async {
    final v = await _methods.invokeMapMethod<Object?, Object?>(
      'lastManualScan',
    );
    return v == null ? null : LocalScanSnapshot.fromMap(v);
  }

  @override
  Future<bool> hasAudioAccess() async =>
      (await _methods.invokeMethod<bool>('hasAudioAccess'))!;

  @override
  Future<bool> requestAudioAccess() async =>
      (await _methods.invokeMethod<bool>('requestAudioAccess'))!;

  @override
  Future<LocalMusicFolder?> chooseFolder() async {
    final value = await _methods.invokeMapMethod<Object?, Object?>(
      'chooseFolder',
    );
    return value == null ? null : LocalMusicFolder.fromMap(value);
  }

  @override
  Future<List<LocalMusicFolder>> folders() async {
    final values = (await _methods.invokeListMethod<Object?>('folders'))!;
    return List.unmodifiable(
      values.map(
        (value) => LocalMusicFolder.fromMap(value as Map<Object?, Object?>),
      ),
    );
  }

  @override
  Future<void> forgetFolder(String folderId) =>
      _methods.invokeMethod<void>('forgetFolder', {'folderId': folderId});

  @override
  Future<LocalScanSnapshot?> scanLibrary() async {
    Future<LocalScanSnapshot> start() async => LocalScanSnapshot.fromMap(
      (await _methods.invokeMapMethod<Object?, Object?>('scanLibrary'))!,
    );

    try {
      return await start();
    } on PlatformException catch (error) {
      if (error.code != 'audioPermission') rethrow;
      if (!await requestAudioAccess()) return null;
      return start();
    }
  }

  @override
  Future<LocalScanSnapshot> startScan({
    String? folderId,
    bool forceMetadataRead = false,
  }) async => LocalScanSnapshot.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('startScan', {
      'folderId': folderId,
      'forceMetadataRead': forceMetadataRead,
    }))!,
  );

  @override
  Future<bool> cancelScan(String scanId) async =>
      (await _methods.invokeMethod<bool>('cancelScan', {'scanId': scanId}))!;

  @override
  Future<LocalTrackPage> tracks({
    String query = '',
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 50,
  }) async => LocalTrackPage.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('tracks', {
      'query': query,
      'browse': ?browse,
      'offset': offset,
      'limit': limit,
    }))!,
  );

  @override
  Future<LocalAlbumPage> albums({
    String query = '',
    String? albumArtist,
    String sort = 'album',
    bool descending = false,
    Map<String, Object?>? browse,
    int offset = 0,
    int limit = 60,
  }) async => LocalAlbumPage.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('albums', {
      'query': query,
      'albumArtist': ?albumArtist,
      'sort': sort,
      'descending': descending,
      'browse': ?browse,
      'offset': offset,
      'limit': limit,
    }))!,
  );

  @override
  Future<({LocalTrackPage page, Duration duration})> albumTrackPage(
    String albumId, {
    required int offset,
    required int limit,
  }) async {
    final value = (await _methods.invokeMapMethod<Object?, Object?>(
      'albumTrackPage',
      {'albumId': albumId, 'offset': offset, 'limit': limit},
    ))!;
    return (
      page: LocalTrackPage.fromMap(value),
      duration: Duration(milliseconds: value['durationMs'] as int),
    );
  }

  @override
  Future<List<LocalMusicTrack>> albumTracks(String albumId) async {
    final values = (await _methods.invokeListMethod<Object?>('albumTracks', {
      'albumId': albumId,
    }))!;
    return List.unmodifiable(
      values.map(
        (value) => LocalMusicTrack.fromMap(value as Map<Object?, Object?>),
      ),
    );
  }

  @override
  Future<LocalMusicTrack?> readTrackDetails(String trackId) async {
    final value = await _methods.invokeMapMethod<Object?, Object?>(
      'readTrackDetails',
      {'trackId': trackId},
    );
    return value == null ? null : LocalMusicTrack.fromMap(value);
  }

  @override
  Future<LocalTrackTags?> readTrackTags(String trackId) async {
    final value = await _methods.invokeMapMethod<Object?, Object?>(
      'readTrackTags',
      {'trackId': trackId},
    );
    return value == null ? null : LocalTrackTags.fromMap(value);
  }

  @override
  Future<LocalTrackLyrics> readTrackLyrics(String trackId) async =>
      LocalTrackLyrics.fromMap(
        (await _methods.invokeMapMethod<Object?, Object?>('readTrackLyrics', {
          'trackId': trackId,
        }))!,
      );

  @override
  Future<LocalLyricsDocument> readLyricsFile(
    String trackId,
    String path,
  ) async => LocalLyricsDocument.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('readLyricsFile', {
      'trackId': trackId,
      'path': path,
    }))!,
  );

  @override
  Future<LocalLyricsDocument?> chooseLyricsFile() async {
    final value = await _methods.invokeMapMethod<Object?, Object?>(
      'chooseLyricsFile',
    );
    return value == null ? null : LocalLyricsDocument.fromMap(value);
  }

  @override
  Future<LocalLyricsPreview> previewLyrics(
    String text, {
    String? fileName,
  }) async => LocalLyricsPreview.fromMap(
    (await _methods.invokeMapMethod<Object?, Object?>('previewLyrics', {
      'text': text,
      'fileName': ?fileName,
    }))!,
  );

  @override
  Future<void> saveTrackTags(
    String trackId, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? genre,
    String? composer,
    int? trackNumber,
    int? discNumber,
    int? year,
    String? lyrics,
    Uint8List? artworkBytes,
    bool removeArtwork = false,
    Map<String, List<String>>? extraTags,
  }) => _methods.invokeMethod<void>('saveTrackTags', {
    'trackId': trackId,
    'patch': {
      'title': ?title,
      'artist': ?artist,
      'album': ?album,
      'albumArtist': ?albumArtist,
      'genre': ?genre,
      'composer': ?composer,
      'trackNumber': ?trackNumber,
      'discNumber': ?discNumber,
      'year': ?year,
      'lyrics': ?lyrics,
      'artworkBytes': ?artworkBytes,
      if (removeArtwork) 'removeArtwork': true,
      'extraTags': ?extraTags,
    },
  });
}
