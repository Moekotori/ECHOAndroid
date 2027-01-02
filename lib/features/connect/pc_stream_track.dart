import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';

import '../../design/cover_art.dart';
import 'playback_continuation.dart';

CoverArt pcTrackCover(CompanionSession session, LinkCatalogEntry entry) {
  final id = entry.coverId;
  return CoverArt(
    entry.id.hashCode,
    loadBytes: id == null
        ? null
        : (size) async => (await session.catalog.thumbnail(
            id,
            size: size,
            songId: entry.id,
          ))?.bytes,
  );
}

Future<LocalLinkTrack> grantPcTrack(
  CompanionSession session,
  LinkDevice device,
  LinkCatalogEntry entry,
) async {
  final stream = await (device.canControlPlayback
      ? session.catalog.phoneStream(
          entry.id,
          sourceRange: true,
          acceptDsd: LocalPlayback.supportsDsd,
          acceptTta: LocalPlayback.supportsTta,
        )
      : session.catalog.stream(
          entry.id,
          sourceRange: true,
          acceptDsd: LocalPlayback.supportsDsd,
        ));
  if (stream.expiresAt case final expiry?
      when !expiry.isAfter(DateTime.now())) {
    throw const LinkException('Stream expired');
  }
  final track = stream.track;
  final range = stream.sourceRange;
  return LocalLinkTrack(
    sourceKey: linkPlaybackSourceKey(session, device),
    trackId: entry.id,
    url: stream.url,
    title: track['title'] as String? ?? entry.title,
    artist: track['artist'] as String? ?? entry.subtitle,
    album: track['album'] as String?,
    duration: Duration(
      milliseconds: (track['durationMs'] as num?)?.round() ?? 0,
    ),
    clipStart: range?.start ?? Duration.zero,
    clipEnd: range?.end,
  );
}
