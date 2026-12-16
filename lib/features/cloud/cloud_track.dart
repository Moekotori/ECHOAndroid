import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import '../library/track.dart';

Track cloudTrack(CloudSource source, CloudEntry entry, {String folder = ''}) =>
    Track(
      id: entry.trackId!,
      title: entry.title.isEmpty ? entry.name : entry.title,
      artist: entry.artist ?? source.provider.label,
      album: entry.album ?? folder,
      duration: entry.duration,
      quality: AudioQuality.lossless(entry.name.split('.').last.toUpperCase()),
      cover: CoverArt(
        entry.trackId.hashCode,
        remoteArtwork: entry.coverKey == null
            ? null
            : (sourceId: source.id, key: entry.coverKey!),
      ),
      indexKey: '#',
    );
