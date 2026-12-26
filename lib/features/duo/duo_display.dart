import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_style.dart';
import '../lyrics/lyrics_surface.dart';
import '../lyrics/lyrics_view.dart';
import '../lyrics/word_effect.dart';
import '../settings/settings_controller.dart';

/// A read-only projection of PlayerPage's already loaded lyrics and clock.
class DuoDisplay extends StatelessWidget {
  const DuoDisplay({
    super.key,
    required this.track,
    required this.clock,
    required this.lines,
    required this.loading,
    required this.style,
  });

  final Track? track;
  final LyricsClock? clock;
  final List<LyricLine> lines;
  final bool loading;
  final LyricsStyle style;

  @override
  Widget build(BuildContext context) {
    final song = track;
    final hue = (song?.cover.hue ?? 204.0).toDouble();
    final accent = HSLColor.fromAHSL(1, hue % 360, .62, .78).toColor();
    final settings = SettingsScope.of(context);
    final surface = LyricsSurface(
      ink: Colors.white,
      dim: const Color(0xffd9e0ed),
      accent: accent,
    );
    final timer = clock;
    final Widget artwork = song == null
        ? AspectRatio(
            aspectRatio: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: accent.withValues(alpha: .18)),
              ),
              child: Center(
                child: Icon(
                  Icons.album_rounded,
                  size: 92,
                  color: accent.withValues(alpha: .72),
                ),
              ),
            ),
          )
        : AspectRatio(
            aspectRatio: 1,
            child: CoverImage(song.cover, radius: 18),
          );
    final Widget lyrics;
    if (song == null || timer == null || lines.isEmpty) {
      lyrics = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            song?.title ?? 'ECHO',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: song == null ? 48 : 32,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: song == null ? 6 : 0,
            ),
          ),
          if (song != null && song.artist.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              song.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 20, color: accent),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            song == null
                ? context.l10n.duoWaiting
                : loading
                ? context.l10n.chatLyricsLoading
                : context.l10n.noLyricsShort,
            style: const TextStyle(fontSize: 17, color: Color(0xffb0bdcd)),
          ),
        ],
      );
    } else {
      lyrics = LyricsView(
        key: ObjectKey(timer),
        lines: lines,
        clock: timer,
        style: style,
        surface: surface,
        fontSize: settings.number('lyricsSize'),
        centered: settings.flag('centerLyrics'),
        showTranslation: settings.flag('translation'),
        translationLanguage: settings.text('lyricsTranslationLanguage'),
        showPronunciation: settings.flag('lyricsPronunciation'),
        wordHighlight: settings.flag('wordHighlight'),
        estimateWordTiming: settings.flag('estimateWordTiming'),
        highlightRomanization: settings.flag('highlightRomanization'),
        wordEffect: WordEffect.parse(settings.text(WordEffect.key)),
        onSeek: (_) {},
      );
    }
    return AbsorbPointer(
      child: ExcludeFocus(
        child: Material(
          color: const Color(0xff0c1018),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-.65, -.18),
                radius: 1.35,
                colors: [
                  HSLColor.fromAHSL(1, hue % 360, .4, .23).toColor(),
                  const Color(0xff0c1018),
                ],
              ),
            ),
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth > box.maxHeight;
                  final side = math.min(
                    box.maxWidth * (wide ? .36 : .54),
                    box.maxHeight * (wide ? .76 : .37),
                  );
                  final cover = SizedBox.square(
                    dimension: side,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        boxShadow: [
                          BoxShadow(
                            blurRadius: 35,
                            offset: Offset(0, 14),
                            color: Colors.black38,
                          ),
                        ],
                      ),
                      child: artwork,
                    ),
                  );
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: box.maxWidth * .05,
                      vertical: wide ? 0 : 22,
                    ),
                    child: Flex(
                      direction: wide ? Axis.horizontal : Axis.vertical,
                      children: [
                        cover,
                        SizedBox(
                          width: wide ? box.maxWidth * .045 : 0,
                          height: wide ? 0 : 24,
                        ),
                        Expanded(
                          child: Align(
                            alignment: wide
                                ? Alignment.centerLeft
                                : Alignment.center,
                            child: lyrics,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
