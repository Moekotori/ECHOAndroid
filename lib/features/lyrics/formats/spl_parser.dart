import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// Adapted from ECHOAndroid EchoSplParser (AGPL-3.0).
abstract final class SplParser {
  static final _time = RegExp(
    r'(?=\[[0-9:.]+\]|<[0-9:.]+>)[\[<](\d{1,3}):(\d{1,2})(?:\.(\d{1,6}))?[\]>]',
  );
  static final _metadata = RegExp(r'^\[([A-Za-z]+):([^\]]*)\]$');

  /// A square timestamp within the lyrics, or a fractional closing timestamp.
  static bool looksLike(String text) => LineSplitter.split(text).any((raw) {
    final row = raw.trim();
    if (!row.startsWith('[')) return false;
    final first = _time.matchAsPrefix(row);
    if (first == null) return false;
    final start = _stamp(first);
    var cursor = first.end;
    var hasText = false;
    for (final tag in _time.allMatches(row, cursor)) {
      hasText = hasText || row.substring(cursor, tag.start).trim().isNotEmpty;
      cursor = tag.end;
      if (hasText &&
          tag[0]!.startsWith('[') &&
          _stamp(tag) > start &&
          (cursor < row.length || tag[3] != null)) {
        return true;
      }
    }
    return false;
  });

  static int _stamp(Match tag) =>
      int.parse(tag[1]!) * 60000 +
      int.parse(tag[2]!) * 1000 +
      fractionMs(tag[3] ?? '');

  static ParsedLyrics parse(String text) {
    final metadata = <String, String>{};
    final rows = SplayTreeMap<int, List<LyricLine>>();
    final gaps = SplayTreeSet<int>();
    var previousStarts = <int>[];
    for (final raw in LineSplitter.split(text)) {
      final row = raw.trim();
      if (row.isEmpty) continue;
      final meta = _metadata.firstMatch(row);
      if (meta != null) {
        metadata[meta[1]!.toLowerCase()] = meta[2]!.trim();
        continue;
      }
      final tags = _time.allMatches(row).take(513).toList();
      if (tags.length > 512) continue;
      var prefix = 0;
      final starts = <int>{};
      var leadingTags = 0;
      for (final tag in tags) {
        if (!tag[0]!.startsWith('[') ||
            row.substring(prefix, tag.start).trim().isNotEmpty) {
          break;
        }
        starts.add(_stamp(tag));
        leadingTags++;
        prefix = tag.end;
      }
      if (leadingTags > 128) continue;
      if (starts.isEmpty) {
        if (tags.isNotEmpty && tags.first.start == 0) continue;
        for (final start in previousStarts) {
          rows[start]!.add(LyricLine(ms(start), row));
        }
        continue;
      }
      final body = row.replaceAll(_time, '').trim();
      if (body.isEmpty) {
        gaps.addAll(starts);
        previousStarts = [];
        continue;
      }
      final trailing = tags.last.end == row.length ? _stamp(tags.last) : null;
      for (final start in starts) {
        final end = trailing != null && trailing >= start ? trailing : null;
        final words = _words(row, tags.skip(leadingTags), prefix, start, end);
        (rows[start] ??= []).add(
          LyricLine(
            ms(start),
            body,
            end: end == null ? null : ms(end),
            words: words,
          ),
        );
      }
      previousStarts = starts.toList();
    }
    final offset = (int.tryParse(metadata['offset'] ?? '') ?? 0).clamp(
      -600000,
      600000,
    );
    Duration shifted(int time) => ms(math.max(0, time + offset));
    final starts = rows.keys.toList();
    final endMarkers = gaps.toList();
    var gap = 0;
    final lines = <LyricLine>[];
    for (final (index, start) in starts.indexed) {
      final group = rows[start]!;
      final line = group.first;
      while (gap < endMarkers.length && endMarkers[gap] <= start) {
        gap++;
      }
      var end = line.end?.inMilliseconds;
      end ??= gap < endMarkers.length ? endMarkers[gap] : null;
      if (index + 1 < starts.length) {
        final next = starts[index + 1];
        if (end == null || next < end) end = next;
      }
      final translation = group.skip(1).map((row) => row.text).join('\n');
      lines.add(
        LyricLine(
          shifted(start),
          line.text,
          end: end == null ? null : shifted(end),
          translation: translation.isEmpty ? null : translation,
          words: [
            for (final word in line.words)
              LyricWord(
                shifted(word.start.inMilliseconds),
                word.text,
                end: word.end == null
                    ? null
                    : shifted(word.end!.inMilliseconds),
              ),
          ],
        ),
      );
    }
    return ParsedLyrics(
      format: LyricsFormat.spl,
      lines: lines,
      metadata: metadata,
    );
  }

  static List<LyricWord> _words(
    String row,
    Iterable<RegExpMatch> tags,
    int prefix,
    int start,
    int? end,
  ) {
    if (tags.isEmpty) return const [];
    var cursor = prefix;
    var wordStart = start;
    final words = <LyricWord>[];
    for (final tag in tags) {
      final stamp = _stamp(tag);
      if (stamp < wordStart || (end != null && stamp > end)) continue;
      final segment = row.substring(cursor, tag.start).replaceAll(_time, '');
      if (segment.isNotEmpty) {
        words.add(LyricWord(ms(wordStart), segment, end: ms(stamp)));
      }
      wordStart = stamp;
      cursor = tag.end;
    }
    final tail = row.substring(cursor).replaceAll(_time, '');
    if (tail.isNotEmpty) {
      words.add(
        LyricWord(ms(wordStart), tail, end: end == null ? null : ms(end)),
      );
    }
    final text = words.map((word) => word.text).join();
    if (text.trim() != text) {
      while (words.isNotEmpty && words.first.text.trim().isEmpty) {
        words.removeAt(0);
      }
      while (words.isNotEmpty && words.last.text.trim().isEmpty) {
        words.removeLast();
      }
      if (words.isNotEmpty) {
        final first = words.first;
        words[0] = LyricWord(
          first.start,
          first.text.trimLeft(),
          end: first.end,
        );
        final last = words.last;
        words[words.length - 1] = LyricWord(
          last.start,
          last.text.trimRight(),
          end: last.end,
        );
      }
    }
    return words;
  }
}
