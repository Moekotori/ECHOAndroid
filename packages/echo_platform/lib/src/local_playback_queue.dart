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

/// A contiguous range in the native playlist. Indices always identify
/// occurrences in the original queue, including repeated track IDs.
class LocalQueuePage {
  const LocalQueuePage({
    required this.revision,
    required this.total,
    required this.offset,
    required this.tracks,
    required this.nextUpIndices,
    this.shuffleRevision,
    this.shuffleOrder,
  });

  final int revision, total, offset;
  final List<LocalQueueTrack> tracks;
  final int? shuffleRevision;
  final List<int>? shuffleOrder;

  /// At most two manual entries suffice to test whether any is not current.
  final List<int> nextUpIndices;

  LocalQueueTrack? operator [](int index) =>
      index < offset ? null : tracks.elementAtOrNull(index - offset);

  LocalQueueSnapshot? get complete => tracks.length == total
      ? (
          revision: revision,
          shuffleRevision: shuffleRevision,
          shuffleOrder: shuffleOrder,
          tracks: tracks,
        )
      : null;
}

final class LocalPlaybackQueue {
  const LocalPlaybackQueue();

  static const _channel = MethodChannel('app.echo.platform/playback');

  Future<void> playlist(
    String id,
    String action, {
    String query = '',
    Map<String, Object?>? browse,
  }) => _channel.invokeMethod<void>('playlistQueue', {
    'id': id,
    'action': action,
    'query': query,
    'browse': ?browse,
  });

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
    String? sourceQueueId,
    Map<String, Object?>? continuation,
    required int positionMs,
    required bool playing,
    required String order,
    required double rate,
  }) => _channel.invokeMethod<void>('playLinkHandoff', {
    'tracks': [
      for (final (index, track) in tracks.indexed)
        {
          ...track.playbackArguments,
          if (index == 0) 'sourceQueueId': ?sourceQueueId,
        },
    ],
    'continuation': ?continuation,
    'positionMs': positionMs,
    'playing': playing,
    'order': order,
    'rate': rate,
  });

  Future<
    ({List<String> ids, int startIndex, String? sourceQueueId, bool partial})
  >
  linkHandoffWindow({
    required int revision,
    required int index,
    required String source,
  }) async {
    final result = await _channel.invokeMethod<Object>('linkHandoffWindow', {
      'revision': revision,
      'index': index,
      'source': source,
    });
    if (result is List) {
      return (
        ids: result.cast<String>(),
        startIndex: 0,
        sourceQueueId: null,
        partial: false,
      );
    }
    final map = result as Map;
    return (
      ids: (map['trackIds'] as List).cast<String>(),
      startIndex: map['startIndex'] as int,
      sourceQueueId: map['sourceQueueId'] as String?,
      partial: map['partial'] == true,
    );
  }

  Future<void> pauseHandoff({
    required int revision,
    required int index,
    required String trackId,
  }) => _channel.invokeMethod<void>('pauseHandoff', {
    'revision': revision,
    'index': index,
    'id': trackId,
  });

  static LocalQueueTrack _track(Map<Object?, Object?> row) => (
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
  );

  /// Initial reads may be clamped after an edit. Every continuation and
  /// handoff must match both the original offset and timeline revision.
  Future<LocalQueuePage> window({
    required int offset,
    required int limit,
    int? revision,
    bool includeNextUp = false,
  }) async {
    RangeError.checkNotNegative(offset, 'offset');
    RangeError.checkValueInInterval(limit, 1, 256, 'limit');
    final result = (await _channel
        .invokeMapMethod<Object?, Object?>('queueSnapshot', {
          'window': true,
          'offset': offset,
          'limit': limit,
          'expectedRevision': ?revision,
          if (includeNextUp) 'includeNextUp': true,
        }))!;
    final rows = (result['items'] as List).cast<Map<Object?, Object?>>();
    final actual = result['revision'] as int;
    final total = result['total'] as int? ?? rows.length;
    final start = result['offset'] as int? ?? 0;
    final legacy = result['total'] == null && result['offset'] == null;
    final manual =
        (result['nextUpIndices'] as List?)?.cast<int>() ?? const <int>[];
    if (start < 0 ||
        start > offset ||
        start + rows.length > total ||
        (total > 0 && rows.isEmpty) ||
        manual.length > 2 ||
        manual.any((i) => i < 0 || i >= total) ||
        (revision != null &&
            (revision != actual || (!legacy && start != offset))) ||
        (!legacy && rows.length != (total - start).clamp(0, limit))) {
      throw PlatformException(code: 'queueChanged');
    }
    return LocalQueuePage(
      revision: actual,
      offset: start,
      total: total,
      tracks: List.unmodifiable(rows.map(_track)),
      nextUpIndices: manual,
      shuffleRevision: result['shuffleRevision'] as int?,
      shuffleOrder: (result['shuffleOrder'] as List?)?.cast<int>(),
    );
  }

  Future<LocalQueueSnapshot> snapshot({
    LocalQueueSnapshot? reuse,
    bool Function()? isCurrent,
  }) async {
    Future<Map<Object?, Object?>> page(int offset, [int? expected]) async =>
        (await _channel.invokeMapMethod<Object?, Object?>('queueSnapshot', {
          'limit': 200,
          'offset': offset,
          'expectedRevision': ?expected,
          if (offset == 0 && reuse != null) 'knownRevision': reuse.revision,
        }))!;

    var result = await page(0);
    final revision = result['revision'] as int;
    final order = (result['shuffleOrder'] as List?)?.cast<int>();
    final orderRevision = result['shuffleRevision'] as int?;
    if (result['items'] == null && reuse != null) {
      if (revision != reuse.revision) return snapshot(isCurrent: isCurrent);
      return (
        revision: revision,
        shuffleRevision: orderRevision,
        shuffleOrder: order,
        tracks: reuse.tracks,
      );
    }
    // Older native implementations return the entire list without a total.
    final total = result['total'] as int? ?? (result['items'] as List).length;
    final tracks = <LocalQueueTrack>[];
    while (true) {
      final rows = result['items'] as List?;
      if (result['revision'] != revision ||
          (result['total'] ?? total) != total ||
          (result['offset'] ?? 0) != tracks.length ||
          rows == null ||
          (rows.isEmpty && tracks.length < total) ||
          tracks.length + rows.length > total ||
          isCurrent?.call() == false) {
        throw PlatformException(code: 'queueChanged');
      }
      for (final row in rows.cast<Map<Object?, Object?>>()) {
        tracks.add(_track(row));
      }
      if (tracks.length == total) break;
      result = await page(tracks.length, revision);
    }
    return (
      revision: revision,
      shuffleRevision: orderRevision,
      shuffleOrder: order,
      tracks: List<LocalQueueTrack>.unmodifiable(tracks),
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
