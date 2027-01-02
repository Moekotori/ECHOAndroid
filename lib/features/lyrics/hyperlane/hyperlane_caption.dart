import 'package:material_ui/material_ui.dart';

import '../../../design/motion.dart';
import '../../../design/visual_ticks.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_controller.dart';
import '../lyric_line.dart';
import '../lyric_text.dart';
import '../lyrics_clock.dart';
import '../lyrics_font.dart';
import '../lyrics_style.dart';
import '../lyrics_surface.dart';
import '../word_effect.dart';

/// 当前句按主唱和行尾边界进退。前奏、间奏和曲尾不预先显示下一句。
class HyperlaneCaption extends StatelessWidget {
  const HyperlaneCaption({
    super.key,
    required this.clock,
    required this.surface,
    required this.center,
    required this.onTap,
  });

  final LyricsClock clock;
  final LyricsSurface surface;
  final bool center;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final alignment = center ? Alignment.center : Alignment.centerLeft;
    return Semantics(
      button: true,
      label: context.l10n.lyrics,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ValueListenableBuilder(
          valueListenable: clock.activeRows,
          builder: (context, active, _) {
            final untimed = clock.lines.first.at.isNegative;
            // activeRows 的通知早于滚动锚点更新，直接按时钟选当前主唱。
            final lead = clock.indexAt(clock.now);
            final index = untimed
                ? 0
                : active.contains(lead)
                ? lead
                : active.lastOrNull;
            final line = index == null ? null : clock.lines[index];
            return AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              // 来回拖动时，同一句歌词可以在上一次退场结束前再次出现。
              transitionBuilder: (child, animation) =>
                  FadeTransition(opacity: animation, child: child),
              switchInCurve: const Interval(.22, 1, curve: Curves.easeOutCubic),
              switchOutCurve: const Interval(.48, 1, curve: Curves.easeIn),
              layoutBuilder: (current, old) => Stack(
                alignment: alignment,
                fit: StackFit.expand,
                children: [
                  for (final line in [?old.lastOrNull, ?current])
                    ExcludeSemantics(
                      key: line.key,
                      excluding: line != current,
                      child: TickerMode(enabled: line == current, child: line),
                    ),
                ],
              ),
              child: index == null || line == null || line.text.trim().isEmpty
                  ? null
                  : _CaptionLine(
                      key: ValueKey((clock, index)),
                      clock: clock,
                      index: index,
                      line: line,
                      center: center,
                      surface: surface,
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _CaptionLine extends StatefulWidget {
  const _CaptionLine({
    super.key,
    required this.clock,
    required this.index,
    required this.line,
    required this.center,
    required this.surface,
  });
  final LyricsClock clock;
  final int index;
  final LyricLine line;
  final bool center;
  final LyricsSurface surface;

  @override
  State<_CaptionLine> createState() => _CaptionLineState();
}

class _CaptionLineState extends State<_CaptionLine> with VisualTicks {
  final _sung = ValueNotifier(0.0);
  final _pronounced = ValueNotifier(0.0);
  // The widget is keyed by clock and row index.
  late final _offsets = widget.line.pronunciationOffsets();
  int _readingLength = 0;

  @override
  void initState() {
    super.initState();
    widget.clock.sampledPosition.addListener(_onSeek);
  }

  void _onSeek() {
    if (!widget.clock.running.value) onVisualTick(Duration.zero);
  }

  @override
  void onVisualTick(Duration delta) {
    final line = widget.line;
    final end = widget.clock.endOf(widget.index);
    final now = widget.clock.now;
    _sung.value = line.hasWords
        ? line.sungChars(now, lineEnd: end)
        : end == null || end <= line.at
        ? 0
        : line.text.length *
              ((now - line.at).inMicroseconds / (end - line.at).inMicroseconds)
                  .clamp(0.0, 1.0);
    if (_readingLength > 0) {
      _pronounced.value = line.romanizationWords.isNotEmpty
          ? line.pronouncedChars(now, lineEnd: end)
          : line.readingProgress(_sung.value, _readingLength, _offsets);
    }
  }

  @override
  void dispose() {
    widget.clock.sampledPosition.removeListener(_onSeek);
    _pronounced.dispose();
    _sung.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final line = widget.line;
    final end = widget.clock.endOf(widget.index);
    final sweep =
        settings.flag('wordHighlight') &&
        !line.at.isNegative &&
        !Motion.reduced(context) &&
        (line.hasWords ||
            settings.flag('estimateWordTiming') &&
                !MotionPreference.calmOf(context) &&
                end != null &&
                end > line.at);
    final companions = line.companions(
      showPronunciation: settings.flag('lyricsPronunciation'),
      showTranslation: settings.flag('translation'),
      language: settings.text('lyricsTranslationLanguage'),
    );
    final reading = line.displayReading;
    final pronounce =
        reading != null &&
        companions.firstOrNull?.trim() == reading.trim() &&
        settings.flag('wordHighlight') &&
        settings.flag('highlightRomanization') &&
        !line.at.isNegative &&
        !Motion.reduced(context) &&
        (line.hasWords ||
            line.romanizationWords.isNotEmpty ||
            !MotionPreference.calmOf(context) && end != null && end > line.at);
    _readingLength = pronounce ? companions.first.length : 0;
    final align = widget.center ? TextAlign.center : TextAlign.start;
    final fontSize = settings.number('lyricsSize');
    return ValueListenableBuilder(
      valueListenable: widget.clock.running,
      builder: (context, running, child) {
        visualRate = running && (sweep || pronounce)
            ? VisualRate.animation(context)
            : null;
        if (sweep || pronounce) onVisualTick(Duration.zero);
        return child!;
      },
      child: LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: widget.center ? Alignment.center : Alignment.centerLeft,
          child: SizedBox(
            width: box.maxWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DefaultTextStyle.merge(
                  textAlign: align,
                  style: TextStyle(
                    fontSize: fontSize,
                    height: 1.28,
                    fontWeight: FontWeight.w700,
                    color: widget.surface.ink,
                  ),
                  child: LyricText(
                    LyricLineState(
                      text: line.text,
                      index: widget.index,
                      offset: 0,
                      start: line.at,
                      fontSize: fontSize,
                      surface: widget.surface,
                      sweep: sweep ? _sung : null,
                      effect: WordEffect.parse(settings.text(WordEffect.key)),
                      holds: sweep ? line.heldChars() : const {},
                    ),
                    restOpacity: .58,
                  ),
                ),
                for (final (i, text) in companions.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: DefaultTextStyle.merge(
                      textAlign: align,
                      style: lyricsFontStyle(
                        context,
                        TextStyle(
                          color: const Color(0xcbeaeafa),
                          height: 1.3,
                          fontSize: fontSize * .69,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      child: i == 0 && pronounce
                          ? LyricText(
                              LyricLineState(
                                text: text,
                                index: widget.index,
                                offset: 0,
                                start: line.at,
                                centered: widget.center,
                                fontSize: fontSize * .69,
                                surface: widget.surface,
                                sweep: _pronounced,
                                effect: WordEffect.parse(
                                  settings.text(WordEffect.key),
                                ),
                              ),
                              restOpacity: .3,
                            )
                          : Text(text),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
