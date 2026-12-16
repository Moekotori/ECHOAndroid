import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/cover_crossfade.dart';
import '../library/track.dart';
import '../lyrics/styles/groove_record.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import 'poster_artwork.dart';
import 'scrapbook_artwork.dart';

class LegacyPlayerArtwork extends StatelessWidget {
  const LegacyPlayerArtwork({
    super.key,
    required this.look,
    required this.track,
    required this.title,
    required this.playing,
  });

  final LegacyLyricsLook look;
  final Track track;
  final String title;
  final bool playing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final side = math.min(bounds.maxWidth, bounds.maxHeight);
      final photo = CoverCrossfade(
        cover: track.cover,
        duration: const Duration(milliseconds: 420),
        builder: (context, artwork) =>
            CoverImage(artwork, radius: 0, border: false),
      );
      return switch (look) {
        LegacyLyricsLook.typePoster =>
          side < 120 ? photo : PosterArtwork(track: track, title: title),
        LegacyLyricsLook.scrapbook => ScrapbookPhoto(
          photo: photo,
          side: side,
          album: track.album,
          year: track.year,
          quality: track.quality,
        ),
        LegacyLyricsLook.grooveSpiral => GrooveRecord(
          cover: track.cover,
          current: [
            title,
            track.artist,
            track.album,
            track.quality.badge,
          ].where((part) => part.trim().isNotEmpty).join('  ·  '),
          playing: playing,
        ),
        _ => photo,
      };
    },
  );
}
