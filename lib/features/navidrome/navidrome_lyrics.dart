import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show mergeSort;

import '../lyrics/formats/lyrics_parser.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyric_sidecars.dart';

List<LyricLine> parseNavidromeLyrics(NavidromeLyricsData response) {
  final versions = <_LyricsVersion>[];
  for (final source in response.structured.take(32)) {
    try {
      final data = jsonDecode(source);
      if (data is Map<String, Object?>) {
        final version = _LyricsVersion(data);
        if (version.lines.isNotEmpty) versions.add(version);
      }
    } on FormatException {
      continue;
    }
  }
  if (versions.isEmpty) {
    return LyricsParser.parse(response.text ?? '').lines;
  }
  final main = versions.where((v) => v.kind == '' || v.kind == 'main').toList();
  if (response.text case final String text when main.isEmpty) {
    final lines = LyricsParser.parse(text).lines;
    if (lines.any((line) => line.text.trim().isNotEmpty)) return lines;
  }
  final candidates = main.isEmpty ? versions : main;
  final primary = candidates.firstWhere(
    (v) => v.synced,
    orElse: () => candidates.first,
  );
  if (versions.length == 1) return primary.lines;
  final alternates = List.generate(
    primary.lines.length,
    (_) => <LyricAlternate>[],
  );
  for (final version in versions) {
    if (identical(version, primary)) continue;
    final isRoman =
        version.kind == 'pronunciation' ||
        (version.language.endsWith('-latn') &&
            version.language.split('-').first ==
                primary.language.split('-').first);
    final isTranslation =
        version.kind == 'translation' ||
        (version.kind == '' &&
            version.language.isNotEmpty &&
            !{'und', 'xxx'}.contains(version.language) &&
            version.language.split('-').first !=
                primary.language.split('-').first);
    if (!isRoman && !isTranslation) continue;
    final matches = alignLyricCompanion(primary.lines, version.lines, 350);
    for (final (index, text) in matches.indexed) {
      if (text == null || text == primary.lines[index].text) continue;
      final rows = alternates[index];
      final role = isRoman ? 'romanization' : 'translation';
      if (rows.any(
        (row) => row.role == role && row.language == version.language,
      )) {
        continue;
      }
      rows.add(LyricAlternate(role, text, language: version.language));
    }
  }
  return [
    for (final (index, line) in primary.lines.indexed)
      if (alternates[index].isEmpty)
        line
      else
        line.copyWith(
          translation: alternates[index]
              .where((row) => row.role == 'translation')
              .firstOrNull
              ?.text,
          romanization: alternates[index]
              .where((row) => row.role == 'romanization')
              .firstOrNull
              ?.text,
          alternates: alternates[index],
        ),
  ];
}

class _LyricsVersion {
  _LyricsVersion(Map<String, Object?> data)
    : kind = _label(data['kind']),
      language = _label(data['lang']).replaceAll('_', '-'),
      lines = _read(data);

  final String kind, language;
  bool get synced => lines.isNotEmpty && !lines.first.at.isNegative;
  final List<LyricLine> lines;

  static List<LyricLine> _read(Map<String, Object?> data) {
    final synced = data['synced'] != false;
    final delta = data['offset'];
    final offset = delta is num && delta.isFinite
        ? delta.toInt().clamp(-600000, 600000)
        : 0;
    final lines = data['line'];
    if (lines is! List) return const [];
    final cues = <int, List<Map<String, Object?>>>{};
    for (final cue in _maps(data['cueLine']).take(20000)) {
      if (cue['index'] case final int index) (cues[index] ??= []).add(cue);
    }
    Duration at(int ms) {
      const maximum = 604800000;
      return Duration(
        milliseconds: (ms.clamp(0, maximum + 600000) - offset).clamp(
          0,
          maximum,
        ),
      );
    }

    final timed = <LyricLine>[];
    final plain = <String>[];
    for (final (index, line) in lines.take(20000).indexed) {
      if (line is! Map) continue;
      final value = line['value'];
      if (value is! String) continue;
      final start = line['start'];
      if (value.trim().isNotEmpty) plain.add(value);
      if (!synced || start is! int || start < 0) continue;
      final speech = cues[index];
      final words =
          speech != null &&
              speech.length == 1 &&
              speech.single['value'] == value
          ? _words(value, _maps(speech.single['cue']), at, start)
          : const <LyricWord>[];
      timed.add(LyricLine(at(start), value, words: words));
    }
    if (!timed.any((line) => line.text.trim().isNotEmpty)) {
      return [for (final text in plain) LyricLine(LyricLine.untimed, text)];
    }
    mergeSort(timed, compare: (a, b) => a.at.compareTo(b.at));
    return timed;
  }

  static List<LyricWord> _words(
    String line,
    List<Map<String, Object?>> cues,
    Duration Function(int) at,
    int lineStart,
  ) {
    if (cues.isEmpty) return const [];
    final bytes = utf8.encode(line);
    final words = <LyricWord>[];
    var cursor = 0;
    var last = lineStart;
    try {
      for (final cue in cues) {
        final start = cue['start'];
        final end = cue['end'];
        final from = cue['byteStart'];
        final to = cue['byteEnd'];
        if (start is! int ||
            end is! int ||
            start < last ||
            end < start ||
            from is! int ||
            to is! int ||
            from < cursor ||
            to < from ||
            to >= bytes.length) {
          return const [];
        }
        if (from > cursor) {
          words.add(
            LyricWord(
              at(last),
              utf8.decode(bytes.sublist(cursor, from)),
              end: at(start),
            ),
          );
        }
        words.add(
          LyricWord(
            at(start),
            utf8.decode(bytes.sublist(from, to + 1)),
            end: at(end),
          ),
        );
        cursor = to + 1;
        last = end;
      }
      if (cursor < bytes.length) {
        words.add(LyricWord(at(last), utf8.decode(bytes.sublist(cursor))));
      }
      return words;
    } on FormatException {
      return const [];
    }
  }

  static List<Map<String, Object?>> _maps(Object? values) => values is List
      ? values.whereType<Map<String, Object?>>().toList()
      : const [];

  static String _label(Object? value) =>
      value is String ? value.trim().toLowerCase() : '';
}
