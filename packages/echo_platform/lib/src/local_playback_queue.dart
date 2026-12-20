import 'package:flutter/services.dart';

import 'local_playback.dart';

enum LocalQueueAction { play, move, remove, clear, reshuffle }

typedef LocalQueueTrack = ({
  String id,
  String title,
  String artist,
  String album,
  Duration duration,
  bool hasArtwork,
  bool nextUp,
  List<String> smartRadioReasons,
  String? entryId,
});

typedef LocalQueueSnapshot = ({
  int revision,
  int? shuffleRevision,
  List<LocalQueueTrack> tracks,
  List<int>? shuffleOrder,
});

final class LocalPlaybackQueue {
  const LocalPlaybackQueue();

  static const _channel = MethodChannel('app.echo.platform/playback');

  Future<void> enqueueAlbum(String albumId, {required bool next}) => _channel
      .invokeMethod<void>('enqueueAlbum', {'albumId': albumId, 'next': next});

  Future<void> setAbLoop(
    String trackId, {
    int? startMs,
    int? endMs,
    bool play = false,
  }) => _channel.invokeMethod<void>('setAbLoop', {
    'trackId': trackId,
    'startMs': startMs,
    'endMs': endMs,
    'clear': startMs == null || endMs == null,
    'play': play,
  });

  Future<void> playLinkHandoff(
    List<LocalLinkTrack> tracks, {
    required int positionMs,
    required bool playing,
    required String order,
    required double rate,
  }) => _channel.invokeMethod<void>('playLinkHandoff', {
    'tracks': [for (final track in tracks) track.playbackArguments],
    'positionMs': positionMs,
    'playing': playing,
    'order': order,
    'rate': rate,
  });

  Future<List<String>> linkHandoffWindow({
    required int revision,
    required int index,
    required String source,
  }) async => (await _channel.invokeListMethod<String>('linkHandoffWindow', {
    'revision': revision,
    'index': index,
    'source': source,
  }))!;

  Future<void> pauseHandoff({
    required int revision,
    required int index,
    required String trackId,
  }) => _channel.invokeMethod<void>('pauseHandoff', {
    'revision': revision,
    'index': index,
    'id': trackId,
  });

  Future<LocalQueueSnapshot> snapshot({LocalQueueSnapshot? reuse}) async {
    final result = (await _channel.invokeMapMethod<Object?, Object?>(
      'queueSnapshot',
      reuse == null ? null : {'knownRevision': reuse.revision},
    ))!;
    final revision = result['revision'] as int;
    final order = (result['shuffleOrder'] as List?)?.cast<int>();
    final orderRevision = result['shuffleRevision'] as int?;
    if (result['items'] == null && reuse != null) {
      if (revision != reuse.revision) return snapshot();
      return (
        revision: revision,
        shuffleRevision: orderRevision,
        shuffleOrder: order,
        tracks: reuse.tracks,
      );
    }
    return (
      revision: revision,
      shuffleRevision: orderRevision,
      shuffleOrder: order,
      tracks: List<LocalQueueTrack>.unmodifiable([
        for (final row
            in (result['items'] as List).cast<Map<Object?, Object?>>())
          (
            id: row['id'] as String,
            title: row['title'] as String? ?? '',
            artist: row['artist'] as String? ?? '',
            album: row['album'] as String? ?? '',
            duration: Duration(milliseconds: row['durationMs'] as int),
            hasArtwork: row['hasArtwork'] == true,
            nextUp: row['nextUp'] == true,
            smartRadioReasons:
                (row['smartRadioReasons'] as List?)?.cast<String>() ?? const [],
            entryId: row['entryId'] as String?,
          ),
      ]),
    );
  }

  Future<void> edit(
    LocalQueueAction action,
    int revision, {
    int? index,
    int? destination,
  }) => _channel.invokeMethod('editQueue', {
    'action': action.name,
    'revision': revision,
    'index': ?index,
    'destination': ?destination,
  });
}
