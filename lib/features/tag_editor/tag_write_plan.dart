import 'package:echo_platform/echo_platform.dart';

typedef DeviceTagPatch = Map<String, Object>;

Map<String, List<String>> replayGainEdits({
  required bool album,
  required double? db,
  required bool opus,
}) {
  final key = album
      ? LocalTrackTags.replayGainAlbumKey
      : LocalTrackTags.replayGainTrackKey;
  final opusKey = album
      ? LocalTrackTags.opusAlbumGainKey
      : LocalTrackTags.opusTrackGainKey;
  if (!opus) {
    return {
      key: db == null ? [] : ['${db.toStringAsFixed(2)} dB'],
    };
  }
  return {
    key: const [],
    opusKey: db == null ? [] : ['${((db - 5) * 256).round()}'],
  };
}

String tagValueText(Object? value) => switch (value) {
  final List<Object?> entries => entries.join(' · '),
  null || 0 => '',
  _ => value.toString(),
};

Object? deviceTagValue(LocalTrackTags tags, String key) => switch (key) {
  'title' => tags.title,
  'artist' => tags.artist,
  'album' => tags.album,
  'albumArtist' => tags.albumArtist,
  'composer' => tags.composer,
  'genre' => tags.genre,
  'year' => tags.year,
  'trackNumber' => tags.trackNumber,
  'discNumber' => tags.discNumber,
  _ => tags.extraTags[key],
};

bool sameTagValue(Object? left, Object? right) {
  if (left is List || right is List) {
    final a = left is List ? left : const [];
    final b = right is List ? right : const [];
    return a.length == b.length &&
        Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
  }
  return tagValueText(left) == tagValueText(right);
}

Future<void> saveDeviceTagPatch(
  LocalMusicLibrary library,
  String id,
  DeviceTagPatch patch,
) {
  final extras = <String, List<String>>{
    for (final entry in patch.entries)
      if (entry.value is List<String>) entry.key: entry.value as List<String>,
  };
  return library.saveTrackTags(
    id,
    title: patch['title'] as String?,
    artist: patch['artist'] as String?,
    album: patch['album'] as String?,
    albumArtist: patch['albumArtist'] as String?,
    composer: patch['composer'] as String?,
    genre: patch['genre'] as String?,
    year: patch['year'] as int?,
    trackNumber: patch['trackNumber'] as int?,
    discNumber: patch['discNumber'] as int?,
    extraTags: extras.isEmpty ? null : extras,
  );
}
