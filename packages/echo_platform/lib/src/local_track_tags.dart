import 'package:flutter/foundation.dart';

@immutable
final class LocalTrackTags {
  /// Maximum embedded lyrics length in UTF-16 code units, matching Android.
  static const maxLyricsLength = 256 * 1024;
  static const maxTextLength = 4096;
  static const replayGainTrackKey = 'REPLAYGAIN_TRACK_GAIN';
  static const replayGainAlbumKey = 'REPLAYGAIN_ALBUM_GAIN';
  static const opusTrackGainKey = 'R128_TRACK_GAIN';
  static const opusAlbumGainKey = 'R128_ALBUM_GAIN';
  static const minReplayGainDb = -40.0;
  static const maxReplayGainDb = 20.0;

  const LocalTrackTags({
    required this.title,
    required this.artist,
    required this.canEdit,
    this.album,
    this.albumArtist,
    this.genre,
    this.composer,
    this.trackNumber,
    this.discNumber,
    this.year,
    this.lyrics,
    this.artworkUri,
    this.hasEmbeddedArtwork,
    this.extraTags = const {},
    this.extraTagOrigins = const {},
    this.opusTags = false,
  });

  factory LocalTrackTags.fromMap(Map<Object?, Object?> value) => LocalTrackTags(
    title: value['title'] as String,
    artist: value['artist'] as String,
    canEdit: value['canEdit'] as bool,
    album: value['album'] as String?,
    albumArtist: value['albumArtist'] as String?,
    genre: value['genre'] as String?,
    composer: value['composer'] as String?,
    trackNumber: value['trackNumber'] as int?,
    discNumber: value['discNumber'] as int?,
    year: value['year'] as int?,
    lyrics: value['lyrics'] as String?,
    artworkUri: value['artworkUri'] as String?,
    hasEmbeddedArtwork: value['hasEmbeddedArtwork'] as bool?,
    extraTags: Map.unmodifiable({
      for (final entry
          in (value['extraTags'] as Map<Object?, Object?>? ?? const {}).entries)
        entry.key as String: List<String>.unmodifiable(
          entry.value as List<Object?>,
        ),
    }),
    extraTagOrigins: Map.unmodifiable({
      for (final entry
          in (value['extraTagOrigins'] as Map<Object?, Object?>? ?? const {})
              .entries)
        entry.key as String: List<String>.unmodifiable(
          entry.value as List<Object?>,
        ),
    }),
    opusTags: value['opusTags'] == true,
  );

  final String title;
  final String artist;

  /// Whether the entry represents a whole local file. Save checks format and access.
  final bool canEdit;
  final String? album;
  final String? albumArtist;
  final String? genre;
  final String? composer;
  final int? trackNumber;
  final int? discNumber;
  final int? year;
  final String? lyrics;
  final String? artworkUri;
  final bool? hasEmbeddedArtwork;

  /// Extra text fields present in the audio file, with all values kept in order.
  final Map<String, List<String>> extraTags;
  final Map<String, List<String>> extraTagOrigins;
  final bool opusTags;
}
