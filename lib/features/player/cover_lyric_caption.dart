import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/lyrics_font.dart';
import '../settings/settings_controller.dart';

/// Use the style's original preview for short single-language lines. The
/// current line and its companion share the same bounded space in all styles.
class CoverLyricCaption extends StatelessWidget {
  const CoverLyricCaption({
    super.key,
    required this.line,
    required this.style,
    this.clock,
    this.compact,
    this.inset = 0,
    this.previewRows = 3,
  });

  final LyricLine line;
  final TextStyle style;
  final LyricsClock? clock;
  final Widget? compact;
  final double inset;
  final int previewRows;

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.maybeOf(context);
    final original = line.text.trim();
    if (original.isEmpty) return compact ?? const SizedBox.shrink();
    final companions = line.companions(
      showPronunciation: settings?.flag('lyricsPronunciation') == true,
      showTranslation: settings?.flag('translation') != false,
      language: settings?.text('lyricsTranslationLanguage') ?? '',
    );
    // With room for one companion, prefer a translation of a Latin lead.
    final detail =
        (line.latinLead ? companions.lastOrNull : companions.firstOrNull)
            ?.trim();
    final primary = lyricsFontStyle(context, style);
    final secondary = primary.copyWith(
      height: 1.25,
      fontSize: math.min(14, (primary.fontSize ?? 18) * .82),
      fontWeight: FontWeight.w500,
      color: primary.color?.withValues(alpha: .80),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - inset;
        if (width <= 0 || box.maxHeight <= 0) return const SizedBox.shrink();
        final base = DefaultTextStyle.of(context).style;
        final direction = Directionality.of(context);
        final scaler = MediaQuery.textScalerOf(context);
        TextPainter measure(String text, TextStyle style) => TextPainter(
          text: TextSpan(text: text, style: base.merge(style)),
          textDirection: direction,
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: width);
        final lead = measure(original, primary);
        final extra = detail == null ? null : measure(detail, secondary);
        final source = clock;
        final timed = source != null && !line.at.isNegative;
        final end = line.end ?? source?.endOf(source.value);
        var contentWidth = width;
        late List<String> titles, subtitles;
        try {
          if (compact != null &&
              detail == null &&
              lead.computeLineMetrics().length == 1 &&
              lead.height <= box.maxHeight / previewRows) {
            return compact!;
          }
          // Prefer two balanced rows when the line has no reliable end.
          // Keep timed pages legible and avoid shrinking a long final verse.
          for (final painter in [lead, ?extra]) {
            if (painter.computeLineMetrics().length <= 2) continue;
            final full = painter.maxIntrinsicWidth.ceilToDouble() + 1;
            final limit = !timed
                ? full
                : end == null && full <= width * 4
                ? width * 2
                : width * 1.18;
            var low = width;
            var high = math.min(limit, full);
            painter.layout(maxWidth: high);
            if (painter.computeLineMetrics().length > 2) continue;
            for (var i = 0; i < 5 && high - low > 1; i++) {
              final mid = (low + high) / 2;
              painter.layout(maxWidth: mid);
              if (painter.computeLineMetrics().length > 2) {
                low = mid;
              } else {
                high = mid;
              }
            }
            contentWidth = math.max(contentWidth, high);
          }
          titles = _pages(lead, original, contentWidth);
          subtitles = extra == null
              ? const []
              : _pages(extra, detail!, contentWidth);
          final count = math.max(titles.length, subtitles.length);
          if (count > 1 &&
              extra != null &&
              detail != null &&
              detail == line.displayReading?.trim()) {
            bool fits(TextPainter painter, String text) {
              painter.text = TextSpan(text: text, style: painter.text!.style);
              painter.layout(maxWidth: contentWidth);
              return painter.computeLineMetrics().length <= 2;
            }

            final paired = _readingPages(
              original,
              detail,
              count,
              (title, reading) => fits(extra, reading) && fits(lead, title),
            );
            if (paired != null) {
              titles = [for (final page in paired) page.$1];
              subtitles = [for (final page in paired) page.$2];
            }
          }
        } finally {
          lead.dispose();
          extra?.dispose();
        }
        final count = math.max(titles.length, subtitles.length);
        Widget page(int i) => Padding(
          padding: EdgeInsetsDirectional.only(start: inset),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: contentWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titles[i * titles.length ~/ count],
                    maxLines: 2,
                    style: primary,
                    semanticsLabel: original,
                  ),
                  if (subtitles.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitles[i * subtitles.length ~/ count],
                      maxLines: 2,
                      style: secondary,
                      semanticsLabel: detail,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        if (!timed || count < 2) return page(0);
        final step = end == null || end <= line.at
            ? 2200000
            : math.max(1, (end - line.at).inMicroseconds ~/ count);
        return ValueListenableBuilder<Duration>(
          valueListenable: source.sampledPosition,
          builder: (_, position, _) => page(
            ((position - line.at).inMicroseconds ~/ step).clamp(0, count - 1),
          ),
        );
      },
    );
  }

  // Only align a strict one-syllable-per-character reading. For other text,
  // including ordinary translations, keep the font's own wrapping.
  static final _han = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff]');
  static List<(String, String)>? _readingPages(
    String text,
    String reading,
    int pages,
    bool Function(String, String) fits,
  ) {
    final characters = _han.allMatches(text).toList();
    final syllables = reading.split(RegExp(r'\s+'));
    if (characters.length != syllables.length ||
        pages > syllables.length ||
        RegExp(r'[a-zA-Z0-9ぁ-ヿ]').hasMatch(text)) {
      return null;
    }
    int cut(int i) => i == 0
        ? 0
        : i == characters.length
        ? text.length
        : characters[i].start;
    final result = <(String, String)>[];
    final limit = (syllables.length / pages).ceil();
    var start = 0;
    while (start < syllables.length) {
      // A long syllable may push an evenly divided group onto a third
      // row. Move whole pairs and rebalance the remaining pages.
      final left = syllables.length - start;
      final remainingPages = (left / limit).ceil();
      var end = start + (left / remainingPages).ceil();
      while (end > start) {
        if (end == syllables.length - 1 && end - start > 2) end--;
        final title = text.substring(cut(start), cut(end)).trim();
        final subtitle = syllables.sublist(start, end).join(' ');
        if (fits(title, subtitle)) {
          result.add((title, subtitle));
          break;
        }
        end--;
      }
      if (end == start) return null;
      start = end;
    }
    return result;
  }

  // TextPainter supplies the actual line boundaries for the active font,
  // text scale and writing direction, including grapheme clusters.
  static List<String> _pages(TextPainter painter, String text, double width) {
    painter.layout(maxWidth: width);
    final rows = painter.computeLineMetrics();
    if (rows.length <= 2) return [text];
    final pages = <String>[];
    var start = 0;
    for (var i = 2; i < rows.length; i += 2) {
      final row = rows[i];
      final inside = Offset(
        row.left + row.width / 2,
        row.baseline - row.ascent / 2,
      );
      final cut = painter
          .getLineBoundary(painter.getPositionForOffset(inside))
          .start;
      if (cut <= start || cut >= text.length) continue;
      pages.add(text.substring(start, cut).trimRight());
      start = cut;
    }
    pages.add(text.substring(start));
    return pages;
  }
}
