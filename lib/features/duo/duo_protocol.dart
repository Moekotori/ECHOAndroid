import 'package:flutter/services.dart';

const duoBridge = BasicMessageChannel<Object?>(
  'app.echo/duo_bridge',
  StandardMessageCodec(),
);

/// Only display metadata crosses to engine B. The index, not the track id, is
/// the identity of a row within a revision (queues can contain duplicates).
typedef DeckTrack = ({String id, String title, String artist, int durationMs});

class DeckQueue {
  DeckQueue.fromMap(Map data)
    : revision = data['revision'] as int,
      current = data['currentIndex'] as int?,
      tracks = [
        for (final item in data['items'] as List)
          (
            id: item['id'] as String,
            title: item['title'] as String,
            artist: item['artist'] as String,
            durationMs: item['durationMs'] as int,
          ),
      ];

  DeckQueue.withIndex(DeckQueue previous, this.current)
    : revision = previous.revision,
      tracks = previous.tracks;

  final int revision;
  final int? current;
  final List<DeckTrack> tracks;

  int get initialSelection => hasValidCurrent ? current! : -1;

  bool get hasValidCurrent =>
      tracks.isNotEmpty &&
      current != null &&
      current! >= 0 &&
      current! < tracks.length;
}

class DeckAnchor {
  DeckAnchor.fromMap(Map data)
    : seq = data['seq'] as int,
      revision = data['revision'] as int,
      current = data['currentIndex'] as int?,
      duration = data['durationMs'] as int,
      _position = data['positionMs'] as int,
      speed = (data['speed'] as num).toDouble(),
      playing = data['playing'] == true,
      buffering = data['buffering'] == true,
      playIntent =
          data['playIntent'] as bool? ??
          (data['playing'] == true || data['buffering'] == true),
      hasTrack = data['hasTrack'] == true,
      canSeek = data['canSeek'] == true,
      hasNext = data['hasNext'] == true,
      hasPrevious = data['hasPrevious'] == true;

  final int seq, revision, duration, _position;
  final int? current;
  final double speed;
  final bool playing, buffering, hasTrack, canSeek, hasNext, hasPrevious;
  final bool playIntent;
  final _elapsed = Stopwatch()..start();

  bool get moving => playing && !buffering && hasTrack;
  int get position => at(_elapsed.elapsedMilliseconds);
  int at(int elapsedMs) {
    final value = _position + (moving ? (elapsedMs * speed).round() : 0);
    return duration > 0 ? value.clamp(0, duration) : value;
  }
}
