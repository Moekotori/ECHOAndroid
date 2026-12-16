import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import '../library/track.dart';

CoverArt remoteCover(String source, NavidromeRow row) => CoverArt(
  Object.hash(source, row.coverKey ?? row.key),
  remoteArtwork: row.coverKey == null || !source.startsWith('navidrome-')
      ? null
      : (sourceId: source, key: row.coverKey!),
);

Track navidromeTrack(String source, NavidromeRow row, {bool? favorite}) {
  final song = row.song!;
  final codec = row.suffix.toUpperCase();
  return Track(
    id: song.trackId!,
    title: song.title,
    artist: song.artist ?? '',
    album: song.album ?? '',
    duration: song.duration,
    quality: switch (codec) {
      'MP3' || 'AAC' || 'OPUS' || 'OGG' || 'WMA' => AudioQuality.lossy(
        codec,
        row.bitRate > 0 ? '${row.bitRate}k' : '',
      ),
      _ => AudioQuality.lossless(codec),
    },
    cover: remoteCover(source, row),
    indexKey: '#',
    sampleRateHz: row.sampleRate > 0 ? row.sampleRate : null,
    favorite: favorite ?? row.starred,
    year: row.year > 0 ? row.year : null,
  );
}
