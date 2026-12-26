import 'dart:convert';

import 'package:flutter/foundation.dart' show mergeSort;

import '../lyric_line.dart';
import '../lyric_sidecars.dart';
import 'json_lyrics_parser.dart';
import 'lrc_parser.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// Explicit file names disambiguate LYL end times from YRC durations.
abstract final class AdditionalLyrics {
  static final _section = RegExp(
    r'^\[(lyrics|translation|pronunciation):[ \t]*format@([^,\]\r\n]+)[^\]\r\n]*\]',
    multiLine: true,
    caseSensitive: false,
  );
  static final _lys = RegExp(r'^\[([0-8])\]');
  static final _stamp = RegExp(r'\((\d{1,9}),(\d{1,9})\)');
  static final _lyl = RegExp(r'^\[(\d{1,9}),(\d{1,9})\](.+)');
  static final _mpl = RegExp(r'^\[(\d{1,8})\]\[(\d{1,8})\](.+)');
  static final _ksc = RegExp(
    r"^karaoke\.add\(\s*'([\d:.]+)'\s*,\s*'([\d:.]+)'\s*,\s*'((?:''|[^'])*)'\s*,\s*'([\d, ]+)'\s*\)",
    caseSensitive: false,
  );
  static final _token = RegExp(r'\[[^\[\]]+\]|.', unicode: true);
  static final _field = RegExp(
    r'^( *)(- +)?(text|start_ms|end_ms|words): *(.*)$',
  );

  static ParsedLyrics? parse(String text, String name) {
    if (name.endsWith('.lqe') || text.startsWith('[Lyricify Quick Export]')) {
      return _export(text);
    }
    if (name.endsWith('.lyricsfile.yml') || name.endsWith('.lyricsfile.yaml')) {
      return _blocks(text);
    }
    return switch (name.split('.').last) {
      'lyl' => _timed(text, LyricsFormat.lyl),
      'lys' => _timed(text, LyricsFormat.lys),
      'ksc' => _timed(text, LyricsFormat.ksc),
      'mpl2' => _timed(text, LyricsFormat.mpl2),
      _ => null,
    };
  }

  static ParsedLyrics _export(String text) {
    final headers = _section.allMatches(text).take(32).toList();
    final tracks = <String, List<LyricLine>>{};
    for (final (i, header) in headers.indexed) {
      final role = header[1]!.toLowerCase();
      if (tracks.containsKey(role)) continue;
      final body = text
          .substring(
            header.end,
            i + 1 < headers.length ? headers[i + 1].start : text.length,
          )
          .trim();
      final lines = switch (header[2]!.trim().toLowerCase()) {
        'lyricify syllable' => _timed(body, LyricsFormat.lys).lines,
        'lyricify lines' => _timed(body, LyricsFormat.lyl).lines,
        _ => LrcParser.parse(body).lines,
      };
      if (lines.isNotEmpty) tracks[role] = lines;
    }
    return ParsedLyrics(
      format: LyricsFormat.lqe,
      lines: attachLyricSidecars(
        tracks['lyrics'] ?? const [],
        translation: tracks['translation'] ?? const [],
        romanization: tracks['pronunciation'] ?? const [],
      ),
    );
  }

  static ParsedLyrics _timed(String text, LyricsFormat format) {
    final lines = <LyricLine>[];
    for (final raw in LineSplitter.split(text)) {
      if (lines.length >= 10000) break;
      if (raw.length > 16384) continue;
      final row = raw.trim();
      if (format == LyricsFormat.lys) {
        final role = _lys.firstMatch(row);
        if (role == null) continue;
        final n = int.parse(role[1]!);
        var cursor = role.end;
        final words = <LyricWord>[];
        for (final mark in _stamp.allMatches(row).take(1025)) {
          final at = int.parse(mark[1]!);
          words.add(
            LyricWord(
              ms(at),
              row.substring(cursor, mark.start),
              end: ms(at + int.parse(mark[2]!)),
            ),
          );
          cursor = mark.end;
        }
        if (words.isEmpty || words.length > 1024 || cursor != row.length) {
          continue;
        }
        lines.add(
          LyricLine.timed(
            words.first.start,
            words,
            end: words.last.end,
            speaker: n % 3 == 0 ? null : 'v${n % 3}',
            background: n >= 6,
          ),
        );
      } else if (format == LyricsFormat.ksc) {
        final m = _ksc.firstMatch(row);
        if (m == null) continue;
        final start = parseClockMs(m[1]!);
        final end = parseClockMs(m[2]!);
        if (end <= start) continue;
        final pieces = _token
            .allMatches(m[3]!.replaceAll("''", "'"))
            .map((m) => m[0]!)
            .map(
              (s) => s.length > 1 && s.startsWith('[')
                  ? s.substring(1, s.length - 1)
                  : s,
            )
            .toList();
        final spans = m[4]!
            .split(',')
            .map((s) => int.tryParse(s.trim()))
            .toList();
        var at = start;
        final words = <LyricWord>[];
        if (pieces.length <= 1024 &&
            spans.length == pieces.length &&
            spans.every((d) => d != null && d >= 0 && d <= 360000000)) {
          for (final (i, piece) in pieces.indexed) {
            final begin = at;
            at = (at + spans[i]!).clamp(begin, end);
            words.add(LyricWord(ms(begin), piece, end: ms(at)));
          }
        }
        lines.add(
          LyricLine(ms(start), pieces.join(), end: ms(end), words: words),
        );
      } else {
        final mpl = format == LyricsFormat.mpl2;
        final m = (mpl ? _mpl : _lyl).firstMatch(row);
        if (m == null) continue;
        final start = int.parse(m[1]!) * (mpl ? 100 : 1);
        final end = int.parse(m[2]!) * (mpl ? 100 : 1);
        final body = mpl
            ? m[3]!
                  .split('|')
                  .map((s) => s.startsWith('/') ? s.substring(1) : s)
                  .join('\n')
            : m[3]!;
        if (end > start) lines.add(LyricLine(ms(start), body, end: ms(end)));
      }
    }
    mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
    return ParsedLyrics(format: format, lines: lines);
  }

  // Accept only Lyricsfile scalars. YAML references, tags and includes are ignored.
  static ParsedLyrics _blocks(String text) {
    final rows = <Map<String, Object>>[];
    final plain = <LyricLine>[];
    var mode = '';
    Map<String, Object>? line, target;
    var indent = 1 << 30;
    for (final raw in LineSplitter.split(text)) {
      if (raw.length > 16384 ||
          raw.trim().isEmpty ||
          raw.trimLeft().startsWith('#')) {
        continue;
      }
      if (RegExp('^[a-zA-Z]').hasMatch(raw)) {
        mode = raw.trimRight();
        continue;
      }
      if (mode.startsWith('plain:') && mode.contains('|')) {
        if (plain.length < 10000) {
          plain.add(LyricLine(LyricLine.untimed, raw.trim()));
        }
        continue;
      }
      if (mode != 'lines:') continue;
      final m = _field.firstMatch(raw);
      if (m == null) continue;
      final depth = m[1]!.length;
      if (m[2] != null) {
        target = <String, Object>{};
        if (depth >= indent && line != null) {
          final words = line['words'] as List;
          if (words.length >= 1024) {
            throw const LyricsFormatException(
              LyricsFormat.lyricsfile,
              'Too many words',
            );
          }
          words.add(target);
        } else {
          if (rows.length >= 10000) break;
          line = target;
          rows.add(line);
          indent = 1 << 30;
        }
      } else if (depth <= indent) {
        target = line;
      }
      final key = m[3]!;
      final value = m[4]!.trim();
      if (key == 'words') {
        indent = depth + (m[2]?.length ?? 0);
        line?['words'] = <Map<String, Object>>[];
      } else if (key != 'text') {
        if (int.tryParse(value) case final int n) target?[key] = n;
      } else if (value.startsWith('"')) {
        try {
          if (jsonDecode(value) case final String s) target?[key] = s;
        } on FormatException {
          throw const LyricsFormatException(
            LyricsFormat.lyricsfile,
            'Invalid scalar',
          );
        }
      } else if (value.length > 1 &&
          value.startsWith("'") &&
          value.endsWith("'")) {
        target?[key] = value
            .substring(1, value.length - 1)
            .replaceAll("''", "'");
      } else if (value.isNotEmpty && !'!&*|>[]{}'.contains(value[0])) {
        target?[key] = value.split(' #').first;
      }
    }
    if (rows.isEmpty) {
      return ParsedLyrics(format: LyricsFormat.plain, lines: plain);
    }
    final result = JsonLyricsParser.parse(
      jsonEncode(rows),
      nested: (_, _) => const ParsedLyrics.empty(),
      plain: (_) => const ParsedLyrics.empty(),
    );
    return ParsedLyrics(
      format: result.synced ? LyricsFormat.lyricsfile : LyricsFormat.plain,
      lines: result.lines,
    );
  }
}
