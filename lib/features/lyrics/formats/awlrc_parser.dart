import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mergeSort;

import '../lyric_line.dart';
import 'lrc_parser.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// The [awlrc:...] container used by the native EchoAwlrcParser.
abstract final class AwlrcParser {
  static final _container = RegExp(r'\[awlrc:([^\]]*)\]');
  static final _clock = RegExp(
    r'^\[(\d{1,3}(?::\d{1,3}){0,2})\.(\d{1,3})\](.*)$',
  );
  static final _word = RegExp(r'<(\d{1,9}),(\d{1,9})(?:,\d+)?>([^<]*)');
  static const _keys = {'lrc', 'tlrc', 'rlrc', 'awlrc'};
  static const _maxEncodedLength = 512 * 1024;

  static String stripContainer(String text) => text.replaceAll(_container, '');

  static ParsedLyrics? parse(String text) {
    final payload = _container.firstMatch(text)?[1];
    if (payload == null) return null;
    final tracks = <String, String>{};
    for (final part in payload.split(',')) {
      final separator = part.indexOf(':');
      if (separator < 0 || !_keys.contains(part.substring(0, separator))) {
        continue;
      }
      final encoded = part.substring(separator + 1).trim();
      if (encoded.isEmpty || encoded.length > _maxEncodedLength) continue;
      try {
        tracks[part.substring(0, separator)] = utf8.decode(
          base64.decode(base64.normalize(encoded)),
          allowMalformed: true,
        );
      } on FormatException {
        // Read the other tracks and retain the visible LRC when the payload is damaged.
      }
    }
    if (tracks.isEmpty) return null;

    final outer = LrcParser.parse(stripContainer(text));
    final embedded = tracks['lrc'] == null
        ? null
        : LrcParser.parse(tracks['lrc']!);
    final timed = _track(tracks['awlrc'], timed: true);
    final usesAwlrcClock = timed.isNotEmpty;
    final base = usesAwlrcClock
        ? timed
        : embedded != null && embedded.lines.isNotEmpty
        ? embedded.lines
        : outer.lines;
    if (base.isEmpty) return null;

    List<String?> secondary(String key) {
      final source = tracks[key];
      if (source == null) return List.filled(base.length, null);
      final rows = usesAwlrcClock
          ? _track(source, timed: false)
          : LrcParser.parse(source).lines;
      return _align(base, {for (final row in rows) row.at: row.text});
    }

    final translated = secondary('tlrc');
    final romanized = secondary('rlrc');
    return ParsedLyrics(
      format: base.any((line) => line.hasWords)
          ? LyricsFormat.enhancedLrc
          : LyricsFormat.lrc,
      metadata: {...outer.metadata, ...?embedded?.metadata},
      lines: [
        for (var i = 0; i < base.length; i++)
          base[i].copyWith(
            translation: translated[i],
            romanization: romanized[i],
          ),
      ],
    );
  }

  static List<String?> _align(
    List<LyricLine> base,
    Map<Duration, String> secondary,
  ) {
    if (secondary.isEmpty ||
        base.any((line) => secondary.containsKey(line.at))) {
      return [for (final line in base) secondary[line.at]];
    }
    final times = secondary.keys.toList()..sort();
    final used = <Duration>{};
    final result = <String?>[];
    var index = 0;
    for (final line in base) {
      while (index < times.length && times[index] < line.at) {
        index++;
      }
      Duration? nearest;
      var distance = const Duration(milliseconds: 1001);
      for (final i in [index - 1, index]) {
        if (i < 0 || i >= times.length || used.contains(times[i])) continue;
        final gap = (times[i] - line.at).abs();
        if (gap < distance) {
          nearest = times[i];
          distance = gap;
        }
      }
      if (nearest != null) used.add(nearest);
      result.add(secondary[nearest]);
    }
    return result;
  }

  static List<LyricLine> _track(String? source, {required bool timed}) {
    if (source == null) return const [];
    final lines = <LyricLine>[];
    for (final raw in const LineSplitter().convert(source)) {
      final match = _clock.firstMatch(raw.trim());
      if (match == null) continue;
      final fields = match[1]!.split(':').reversed.map(int.parse).toList();
      if (fields.first > 59 || (fields.length > 1 && fields[1] > 59)) continue;
      final start =
          fields.first * 1000 +
          (fields.length > 1 ? fields[1] * 60000 : 0) +
          (fields.length > 2 ? fields[2] * 3600000 : 0) +
          int.parse(match[2]!);
      final body = match[3]!;
      if (body.length > 16384) continue;
      if (!timed) {
        final text = body.trim();
        if (text.isEmpty || text.length > 2000) continue;
        lines.add(LyricLine(ms(start), text));
      } else {
        final tags = _word.allMatches(body).take(513).toList();
        if (tags.isEmpty || tags.length > 512) continue;
        final words = <LyricWord>[];
        var end = start;
        for (var i = 0; i < tags.length; i++) {
          final tag = tags[i];
          final at = math.max(end, start + int.parse(tag[1]!));
          end = at + math.max(1, int.parse(tag[2]!));
          var text = tag[3]!;
          if (i == 0) text = text.trimLeft();
          if (i == tags.length - 1) text = text.trimRight();
          words.add(LyricWord(ms(at), text, end: ms(end)));
        }
        final text = words.map((word) => word.text).join().trim();
        if (text.isEmpty || text.length > 2000) continue;
        lines.add(LyricLine.timed(ms(start), words, end: ms(end)));
      }
      if (lines.length == 2000) break;
    }
    mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
    return lines;
  }
}
