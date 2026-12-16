import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../backdrops/legacy_player_backdrop.dart';
import '../lyric_text.dart';
import '../lyrics_style.dart';
import 'legacy_lyrics_look.dart';
import 'scrapbook_ink.dart';

class LegacyPlayerLyrics extends LyricsStyle {
  const LegacyPlayerLyrics(this.look);

  final LegacyLyricsLook look;

  @override
  String get name => look.id;

  @override
  LegacyPlayerBackdrop get backdrop => LegacyPlayerBackdrop(look);

  @override
  bool get lineOnCover => true;

  @override
  String? get plainTextFont => look.lyricsFont;

  @override
  double get anchor => look == LegacyLyricsLook.grooveSpiral ? .5 : .37;

  @override
  double rowExtent(double fontSize) => fontSize * 2.7;

  @override
  double lineHorizontalInset(double fontSize, {required bool current}) =>
      look.paperLyrics && look != LegacyLyricsLook.scrapbook ? 20 : 0;

  @override
  TextStyle lineTextStyle(double fontSize, {required bool current}) =>
      TextStyle(
        inherit: false,
        fontFamily: look.lyricsFont,
        fontFamilyFallback: const ['EchoUiSC'],
        fontSize: fontSize + (look.paperLyrics ? 6 : 8),
        fontWeight: FontWeight.w500,
        height: 1.35,
      );

  @override
  TextAlign get alternateAlign =>
      look != LegacyLyricsLook.grooveSpiral &&
          look.paperLyrics &&
          look != LegacyLyricsLook.scrapbook
      ? TextAlign.center
      : TextAlign.start;

  @override
  EdgeInsets get padding => look == LegacyLyricsLook.scrapbook
      // 左边让出当前句前的音符。
      ? const EdgeInsets.fromLTRB(54, 0, 26, 0)
      : const EdgeInsets.symmetric(horizontal: 25);

  /// 纸面风格各行几乎不变淡，译文也保持原样。
  @override
  Widget buildAlternates(
    BuildContext context,
    LyricLineState line,
    Widget alternates,
  ) => line.surface.chrome?.isDark == false
      ? alternates
      : super.buildAlternates(context, line, alternates);

  @override
  Widget buildLine(BuildContext context, LyricLineState line) {
    final paper = line.surface.chrome?.isDark == false;
    final centered =
        look != LegacyLyricsLook.grooveSpiral &&
        look.paperLyrics &&
        look != LegacyLyricsLook.scrapbook;
    final scrapbook = look == LegacyLyricsLook.scrapbook;
    final distance = line.offset.abs();
    final alpha = scrapbook
        ? .5
        : paper
        ? (.8 - distance * .02).clamp(.72, .78)
        : switch (distance) {
            0 || 1 => .78,
            2 => .58,
            3 => .40,
            _ => .28,
          };
    final ink = line.current
        ? line.surface.ink
        : (scrapbook ? line.surface.ink : line.surface.dim).withValues(
            alpha: alpha,
          );
    final text = AnimatedDefaultTextStyle(
      duration: Motion.of(context, Motion.fast),
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: lineTextStyle(line.fontSize, current: line.current).copyWith(
        color: ink,
        shadows: look.isFullBleed
            ? const [Shadow(color: Color(0xFF08080B), blurRadius: 12)]
            : null,
      ),
      child: Padding(
        padding: paper && !scrapbook
            ? const EdgeInsets.symmetric(horizontal: 10)
            : EdgeInsets.zero,
        child: LyricText(line, restOpacity: paper ? .72 : .32),
      ),
    );
    if (scrapbook) {
      // 当前句用荧光笔涂底，句前标一个音符。
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            ScrapbookMarker(
              on: line.current,
              height: line.fontSize * .62,
              bottom: line.fontSize * .3,
              child: text,
            ),
            if (line.current)
              PositionedDirectional(
                start: -24,
                top: 0,
                child: Text(
                  '♪',
                  style: TextStyle(
                    inherit: false,
                    fontSize: line.fontSize,
                    height: 1.35 * (line.fontSize + 6) / line.fontSize,
                    color: line.surface.accent,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Align(
      alignment: centered ? Alignment.center : AlignmentDirectional.centerStart,
      child: Stack(
        children: [
          if (paper && !scrapbook && line.current)
            PositionedDirectional(
              start: 0,
              top: 5,
              bottom: 5,
              child: ColoredBox(
                color: line.surface.accent,
                child: const SizedBox(width: 1),
              ),
            ),
          text,
        ],
      ),
    );
  }
}
