import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import 'track.dart';

Track displayDeviceTrack(LocalMusicTrack track) {
  final parts = track.fileName?.split('.');
  final mime = track.mimeType?.split(';').first.trim().toLowerCase();
  final codec = mime == 'audio/alac' || mime == 'audio/x-alac'
      ? 'ALAC'
      : parts != null && parts.length > 1
      ? parts.last.toUpperCase()
      : mime?.split('/').last.toUpperCase() ?? '';
  final dsdContainer = switch (mime) {
    'audio/dsf' || 'audio/x-dsf' => 'DSF',
    'audio/dff' || 'audio/x-dff' => 'DFF',
    'audio/x-dff-dst' => 'DFF (DST)',
    'audio/x-wavpack-dsd' => 'WavPack DSD',
    _ when codec == 'DSF' || codec == 'DFF' || codec == 'DSD' => codec,
    _ when mime == 'audio/dsd' || mime == 'audio/x-dsd' => 'DSD',
    _ => null,
  };
  final quality = dsdContainer != null
      ? AudioQuality.dsd(dsdFamilyLabel(track.sampleRateHz))
      : switch (codec) {
          'MP3' ||
          'AAC' ||
          'OGG' ||
          'OPUS' ||
          'M4A' => AudioQuality.lossy(codec, '', mqa: track.mqa),
          _ => AudioQuality.lossless(codec, mqa: track.mqa),
        };
  return Track(
    id: track.id,
    title: track.title,
    artist: track.artist,
    album: track.album ?? '',
    duration: track.duration,
    quality: quality,
    cover: CoverArt(
      track.id.hashCode,
      localTrackId: track.hasArtwork ? track.id : null,
    ),
    indexKey: '#',
    folder: track.folder ?? '',
    genre: track.genre ?? '',
    albumArtist: track.albumArtist,
    albumId: track.albumId,
    composer: track.composer,
    fileName: track.fileName,
    sizeBytes: track.sizeBytes,
    favorite: track.favorite,
    rating: track.rating,
    sampleRateHz: track.sampleRateHz,
    channelCount: track.channelCount,
    dsdContainer: dsdContainer,
    year: track.year,
    trackNumber: track.trackNumber,
    discNumber: track.discNumber,
  );
}
