import 'package:flutter/services.dart';

import 'local_track_lyrics.dart';

typedef LocalAlbumReplayGain = ({
  double gain,
  double peak,
  Map<String, ({double gain, double peak, bool opus})> tracks,
});

final class LocalLibraryFiles {
  const LocalLibraryFiles();

  static const _channel = MethodChannel('app.echo.platform/library');

  Future<Map<String, Object?>?> manageLyricModels(String action) =>
      _channel.invokeMapMethod<String, Object?>('manageLyricModels', {
        'action': action,
      });

  Future<List<Map<Object?, Object?>>> compareLyricTimings(
    String trackId,
    String requestId,
    List<List<Map<String, Object>>> candidates, {
    bool background = false,
  }) async =>
      (await _channel.invokeListMethod<Object?>('compareLyricTimings', {
                'trackId': trackId,
                'requestId': requestId,
                'candidates': candidates,
                'background': background,
              }) ??
              const [])
          .cast<Map<Object?, Object?>>();

  Future<bool> exportTrackLyrics(String fileName, String text) async =>
      await _channel.invokeMethod<bool>('exportTrackLyrics', {
        'fileName': fileName,
        'text': text,
      }) ==
      true;

  Future<Map<String, Object?>> inspectLibraryTrack(
    String id, {
    bool preview = false,
  }) async => (await _channel.invokeMapMethod<String, Object?>(
    'inspectLibraryTrack',
    {'trackId': id, 'preview': preview},
  ))!;

  Future<bool> applyLibraryCare(
    String id,
    String revision,
    Map<String, Object> patch,
  ) async =>
      await _channel.invokeMethod<bool>('applyLibraryCare', {
        'trackId': id,
        'revision': revision,
        'patch': patch,
      }) ==
      true;

  Future<String?> lyricAlignmentStatus() =>
      _channel.invokeMethod<String>('lyricAlignmentStatus');

  Future<List<Object?>> alignLyrics(
    String trackId,
    String requestId,
    List<Map<String, Object>> lines, {
    required bool download,
  }) async =>
      await _channel.invokeListMethod<Object?>('alignLyrics', {
        'trackId': trackId,
        'requestId': requestId,
        'lines': lines,
        'download': download,
      }) ??
      const [];

  Future<void> cancelLyricAlignment(String requestId) => _channel
      .invokeMethod<void>('cancelLyricAlignment', {'requestId': requestId});

  Future<bool> exportBackup(Map<String, Object> settings) async =>
      await _channel.invokeMethod<bool>('exportLibraryBackup', {
        'settings': settings,
      }) ==
      true;

  Future<Map<String, Object?>?> pickBackup() =>
      _channel.invokeMapMethod<String, Object?>('pickLibraryBackup');

  Future<Map<String, Object?>?> relinkBackupFolder(String session) =>
      _channel.invokeMapMethod<String, Object?>('relinkBackupFolder', {
        'session': session,
      });

  Future<Map<String, Object?>> restoreBackup([
    String? session,
    String ruleAction = 'keep',
    bool replaceLabels = false,
  ]) async =>
      (await _channel.invokeMapMethod<String, Object?>('restoreLibraryBackup', {
        'session': ?session,
        if (ruleAction != 'keep') 'ruleAction': ruleAction,
        if (replaceLabels) 'replaceLabels': true,
      }))!;

  Future<void> discardBackup([String? session]) => _channel.invokeMethod<void>(
    'discardLibraryBackup',
    {'session': ?session},
  );

  Future<Map<String, Object?>?> pickPlaylist() =>
      _channel.invokeMapMethod<String, Object?>('pickM3u');

  Future<void> importPlaylist([
    int? session,
    Map<String, Object?>? destination,
  ]) => _channel.invokeMethod<Object?>('importM3u', {
    'session': ?session,
    ...?destination,
  });

  Future<void> discardPlaylist([int? session]) =>
      _channel.invokeMethod<void>('discardM3u', {'session': ?session});

  Future<bool> exportPlaylist(
    String id,
    String name, {
    String query = '',
    Map<String, Object?>? browse,
    bool inPage = false,
    String format = 'M3u',
    bool share = false,
  }) async =>
      await _channel.invokeMethod<bool>(share ? 'sharePlaylist' : 'exportM3u', {
        'id': id,
        'name': name,
        if (format != 'M3u') 'format': format,
        if (query.isNotEmpty) 'query': query,
        'browse': ?browse,
        if (inPage) 'inPage': true,
      }) ==
      true;

  Future<String?> changePlaylistCover(String id) =>
      _channel.invokeMethod<String>('changePlaylistCover', {'id': id});

  Future<Uint8List?> pickCover() =>
      _channel.invokeMethod<Uint8List>('pickTagCover');

  /// 应用背景图：系统图片选择器里的任意图片，原生层转正并缩到长边 2560 以内的 JPEG。
  /// 用户取消时返回 null。
  Future<Uint8List?> pickBackgroundImage() =>
      _channel.invokeMethod<Uint8List>('pickBackgroundImage');

  Future<void> shareImage(Uint8List png) =>
      _channel.invokeMethod<void>('shareEchoImage', {'png': png});

  Future<double> analyzeTrackReplayGain(String trackId) async =>
      (await _channel.invokeMethod<num>('analyzeTrackReplayGain', {
        'trackId': trackId,
      }))!.toDouble();

  Future<LocalAlbumReplayGain> analyzeAlbumReplayGain(
    List<String> trackIds,
    String requestId,
  ) async {
    final result = (await _channel.invokeMapMethod<Object?, Object?>(
      'analyzeAlbumReplayGain',
      {'trackIds': trackIds, 'requestId': requestId},
    ))!;
    return (
      gain: (result['albumGain'] as num).toDouble(),
      peak: (result['albumPeak'] as num).toDouble(),
      tracks: {
        for (final entry in (result['tracks'] as List).cast<Map>())
          entry['id'] as String: (
            gain: (entry['gain'] as num).toDouble(),
            peak: (entry['peak'] as num).toDouble(),
            opus: entry['opus'] == true,
          ),
      },
    );
  }

  Future<void> cancelAlbumReplayGain(String requestId) => _channel
      .invokeMethod<void>('cancelAlbumReplayGain', {'requestId': requestId});

  Future<LocalLyricsDocument?> lyricsSelection(String trackId) async {
    final data = await _channel.invokeMapMethod<Object?, Object?>(
      'lyricsSelection',
      {'trackId': trackId},
    );
    return data == null ? null : LocalLyricsDocument.fromMap(data);
  }

  Future<List<LocalLyricsCandidate>> searchTrackLyrics(
    String trackId, {
    String? title,
    String? artist,
    bool builtInOnly = false,
  }) async {
    final rows = await _channel
        .invokeListMethod<Map<Object?, Object?>>('searchTrackLyrics', {
          'trackId': trackId,
          'title': ?title,
          'artist': ?artist,
          if (builtInOnly) 'builtInOnly': true,
        });
    return [
      for (final row in rows ?? const <Map<Object?, Object?>>[])
        LocalLyricsCandidate.fromMap(row),
    ];
  }

  Future<LocalLyricsPreview?> openedLyrics(String trackId) async {
    final response = await _channel.invokeMapMethod<Object?, Object?>(
      'openedLyrics',
      {'trackId': trackId},
    );
    return response == null ? null : LocalLyricsPreview.fromMap(response);
  }

  Future<bool?> cueAssignment(String id) =>
      _channel.invokeMethod<bool>('cueAssignment', {'trackId': id});
  Future<({String token, String audio, List<String> tracks})?> chooseCue(
    String id,
  ) async {
    final result = await _channel.invokeMapMethod<Object?, Object?>(
      'chooseCue',
      {'trackId': id},
    );
    if (result == null) return null;
    return (
      token: result['token'] as String,
      audio: result['audio'] as String,
      tracks: (result['tracks'] as List).cast<String>(),
    );
  }

  Future<void> assignCue(String id, String? token) =>
      _channel.invokeMethod<void>(token == null ? 'clearCue' : 'assignCue', {
        'trackId': id,
        'token': ?token,
      });

  Future<List<(int, int)>> cueChapters(String trackId) async {
    final values = await _channel.invokeListMethod<Object?>('cueChapters', {
      'trackId': trackId,
    });
    return [
      for (final row in values ?? const [])
        if (row case {'index': final int index, 'positionMs': final int ms})
          (index, ms),
    ];
  }

  Future<int?> lyricsFolder(String action) => action == 'choose'
      ? _channel.invokeMethod<int>('chooseLyricsFolder')
      : _channel.invokeMethod<int>('lyricsFolder', {'action': action});

  Future<LocalLyricsPreview?> previewDiscLyrics(
    String id,
    LocalLyricsDocument document,
  ) async {
    final found = await _channel.invokeMapMethod<Object?, Object?>(
      'previewDiscLyrics',
      {'trackId': id, 'text': document.text, 'fileName': document.name},
    );
    return found == null ? null : LocalLyricsPreview.fromMap(found);
  }

  Future<void> saveLyricsSelection(
    String trackId,
    String text,
    String? fileName, {
    bool edited = false,
    bool aligned = false,
    bool onlyMissing = false,
    int? expectedOffset,
    bool? wholeFile,
  }) => _channel.invokeMethod<void>('saveLyricsSelection', {
    'trackId': trackId,
    'text': text,
    'fileName': fileName,
    if (edited || aligned || onlyMissing) 'edited': true,
    if (aligned) 'aligned': true,
    if (onlyMissing) 'onlyMissing': true,
    'expectedOffset': ?expectedOffset,
    'wholeFile': ?wholeFile,
  });

  Future<bool> hasPreviousLyrics(String trackId) async =>
      await _channel.invokeMethod<bool>('hasPreviousLyrics', {
        'trackId': trackId,
      }) ??
      false;

  Future<void> restorePreviousLyrics(String trackId) => _channel
      .invokeMethod<void>('restorePreviousLyrics', {'trackId': trackId});

  Future<void> clearLyricsSelection(String trackId) =>
      _channel.invokeMethod<void>('clearLyricsSelection', {'trackId': trackId});

  Future<void> setLyricsOffset(String trackId, int offsetMs) =>
      _channel.invokeMethod<void>('setLyricsOffset', {
        'trackId': trackId,
        'offsetMs': offsetMs,
      });
  Future<Map<String, Object?>?> lyricsCalibration(String trackId) =>
      _channel.invokeMapMethod<String, Object?>('lyricsCalibration', {
        'trackId': trackId,
      });

  Future<void> setLyricsCalibration(
    String trackId,
    Map<String, int>? calibration,
  ) => _channel.invokeMethod<void>('setLyricsCalibration', {
    'trackId': trackId,
    'calibration': ?calibration,
  });

  Future<LocalLyricsPreview?> onlineLyrics(
    String trackId, {
    bool allowNetwork = true,
  }) async {
    final data = await _channel.invokeMapMethod<Object?, Object?>(
      'onlineTrackLyrics',
      {'trackId': trackId, 'allowNetwork': allowNetwork},
    );
    return data == null ? null : LocalLyricsPreview.fromMap(data);
  }

  Future<void> setSharedLyricsPriority(String priority) => _channel
      .invokeMethod<void>('setSharedLyricsPriority', {'priority': priority});

  Future<LocalLyricsPreview?> onlineLyricsForMetadata({
    required String title,
    required String artist,
    required String album,
    required Duration duration,
  }) async {
    final data = await _channel
        .invokeMapMethod<Object?, Object?>('onlineLyricsForMetadata', {
          'title': title,
          'artist': artist,
          'album': album,
          'durationMs': duration.inMilliseconds,
        });
    return data == null ? null : LocalLyricsPreview.fromMap(data);
  }
}
