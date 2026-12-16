import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../lyric_line.dart';
import 'lrc_parser.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// Adapted from ECHOAndroid EchoLrcxParser (AGPL-3.0). Attachment indices
/// address visible characters, including emoji, in the corresponding LRC row.
abstract final class LrcxParser {
  static final _attachment = RegExp(
    r'^(\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\])\[(tr|tt|fu|ro)(?::([^\]]+))?\](.*)$',
    caseSensitive: false,
  );
  static final _timing = RegExp(r'<(\d{1,9}),(\d{1,6})>');
  static final _finalTime = RegExp(r'<(\d{1,9})>\s*$');
  static final _reading = RegExp(r'<([^,>]+),(\d{1,6}),(\d{1,6})>');

  static bool looksLike(String text) =>
      LineSplitter.split(text).any((row) => _attachment.hasMatch(row.trim()));

  static ParsedLyrics parse(String text) {
    final baseRows = <String>[];
    final attachments = <RegExpMatch>[];
    for (final raw in LineSplitter.split(text)) {
      final row = raw.trim();
      final match = _attachment.firstMatch(row);
      if (match == null) {
        baseRows.add(row);
      } else {
        attachments.add(match);
      }
    }
    final base = LrcParser.parse(baseRows.join('\n'));
    final lines = base.lines.toList();
    final atTime = {
      for (final (index, start) in base.originalStarts.indexed) start: index,
    };
    for (final match in attachments) {
      final original = LrcParser.leadingTime(match[1]!);
      final index = atTime[original];
      final body = match[4]!.trim();
      if (index == null || body.isEmpty || body.length > 16384) continue;
      final line = lines[index];
      final type = match[2]!.toLowerCase();
      var translation = line.translation;
      var romanization = line.romanization;
      var words = line.words;
      final alternates = [...line.alternates];
      if (type == 'tr') {
        translation ??= body;
        if (alternates.length < 8 &&
            !alternates.any(
              (a) =>
                  a.role == 'translation' &&
                  a.language == match[3] &&
                  a.text == body,
            )) {
          alternates.add(
            LyricAlternate('translation', body, language: match[3]),
          );
        }
      } else {
        final characters = line.text.characters.toList();
        if (type == 'tt') {
          words =
              _words(
                characters,
                body,
                original! - base.offset.inMilliseconds,
              ) ??
              words;
        } else {
          final value = _readings(characters, body);
          if (value != null) {
            if (type == 'ro') {
              romanization = value;
            } else {
              romanization ??= value;
              if (alternates.length < 8) {
                alternates.add(LyricAlternate('kana', value));
              }
            }
          }
        }
      }
      lines[index] = LyricLine(
        line.at,
        line.text,
        end: line.end,
        words: words,
        translation: translation,
        romanization: romanization,
        alternates: alternates,
      );
    }
    return ParsedLyrics(
      format: LyricsFormat.lrcx,
      lines: lines,
      metadata: base.metadata,
    );
  }

  static List<LyricWord>? _words(List<String> chars, String body, int start) {
    final tags = [
      for (final tag in _timing.allMatches(body).take(514))
        (int.parse(tag[1]!), int.parse(tag[2]!)),
    ];
    if (tags.isEmpty || tags.length > 513 || tags.first.$2 != 0) return null;
    final finalTime = int.tryParse(_finalTime.firstMatch(body)?[1] ?? '');
    final words = <LyricWord>[];
    for (var i = 0; i < tags.length; i++) {
      final (time, from) = tags[i];
      final next = i + 1 < tags.length ? tags[i + 1] : null;
      final to = next?.$2 ?? chars.length;
      if (to > chars.length ||
          to < from ||
          (next != null && (to == from || next.$1 < time))) {
        return null;
      }
      if (from == to) continue;
      final end = next?.$1 ?? finalTime;
      words.add(
        LyricWord(
          ms(start + time),
          chars.sublist(from, to).join(),
          end: end != null && end > time ? ms(start + end) : null,
        ),
      );
    }
    return words.isEmpty || words.length > 512 ? null : words;
  }

  static String? _readings(List<String> chars, String body) {
    final result = StringBuffer();
    var cursor = 0;
    for (final match in _reading.allMatches(body).take(512)) {
      final start = int.parse(match[2]!);
      final end = int.parse(match[3]!);
      if (start < cursor || end <= start || end > chars.length) continue;
      result
        ..write(chars.sublist(cursor, start).join())
        ..write(match[1]);
      cursor = end;
    }
    if (cursor == 0) return null;
    return (result..write(chars.sublist(cursor).join())).toString();
  }
}
