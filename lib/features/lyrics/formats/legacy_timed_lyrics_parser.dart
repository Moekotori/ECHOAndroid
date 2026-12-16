import 'dart:convert';

import '../lyric_line.dart';
import 'lrc_parser.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// Adapted from ECHOAndroid EchoLegacyTimedLyricsParser (AGPL-3.0).
abstract final class LegacyTimedLyricsParser {
  static final _snc = RegExp(r'^⑩(\d{2})(\d{2})(\d{2})(\d{2})⑿(.*)$');
  static final _trc = RegExp(r'^\[\d{1,3}:(\d{2})(?:[.:]\d{1,3})?\](.*)$');
  static final _offset = RegExp(
    r'^\[offset:\s*([+-]?\d+)\s*\]$',
    caseSensitive: false,
  );
  static final _word = RegExp(r'<(\d{1,9})>([^<]*)');
  static final _duration = RegExp(r'<\d+>');

  static bool looksLike(String text) => LineSplitter.split(text).any((line) {
    final row = line.trim();
    final trc = _trc.firstMatch(row);
    return _snc.hasMatch(row) || (trc != null && _duration.hasMatch(trc[2]!));
  });

  static ParsedLyrics parse(String text, {required bool snc}) {
    final rows = LineSplitter.split(text).map((row) => row.trim()).toList();
    final isSnc = snc || rows.any(_snc.hasMatch);
    final offset = isSnc
        ? 0
        : rows
                  .map((row) => int.tryParse(_offset.firstMatch(row)?[1] ?? ''))
                  .nonNulls
                  .lastOrNull
                  ?.clamp(-600000, 600000) ??
              0;
    final lines = <LyricLine>[];
    for (final row in rows) {
      if (lines.length >= 2000) break;
      if (row.isEmpty || _offset.hasMatch(row)) continue;
      if (isSnc) {
        final match = _snc.firstMatch(row);
        if (match == null) {
          if (lines.isEmpty || row.startsWith('⑩')) continue;
          final last = lines.last;
          if (last.text.length + row.length < 2000) {
            lines[lines.length - 1] = LyricLine(last.at, '${last.text} $row');
          }
          continue;
        }
        final minutes = int.parse(match[2]!);
        final seconds = int.parse(match[3]!);
        final body = match[5]!.trim();
        if (minutes > 59 ||
            seconds > 59 ||
            body.isEmpty ||
            body.length > 2000) {
          continue;
        }
        lines.add(
          LyricLine(
            ms(
              int.parse(match[1]!) * 3600000 +
                  minutes * 60000 +
                  seconds * 1000 +
                  int.parse(match[4]!) * 10,
            ),
            body,
          ),
        );
      } else {
        final line = _trcLine(row, offset);
        if (line != null) lines.add(line);
      }
    }
    return ParsedLyrics(
      format: isSnc ? LyricsFormat.snc : LyricsFormat.trc,
      lines: lines..sort((a, b) => a.at.compareTo(b.at)),
    );
  }

  static LyricLine? _trcLine(String row, int offset) {
    final match = _trc.firstMatch(row);
    if (match == null || int.parse(match[1]!) > 59) return null;
    final body = match[2]!;
    final text = body.replaceAll(_duration, '').trim();
    if (text.isEmpty || text.length > 2000) return null;
    final start = LrcParser.leadingTime(row)! - offset;
    final tags = _word.allMatches(body).take(513).toList();
    if (tags.length > 512) return LyricLine(ms(start), text);
    var cursor = start;
    final words = <LyricWord>[];
    for (final tag in tags) {
      final end = cursor + int.parse(tag[1]!);
      if (tag[2]!.isNotEmpty && end > cursor) {
        words.add(LyricWord(ms(cursor), tag[2]!, end: ms(end)));
      }
      cursor = end;
    }
    if (words.map((word) => word.text).join() != text) {
      return LyricLine(ms(start), text);
    }
    return LyricLine.timed(ms(start), words, end: ms(cursor));
  }
}
