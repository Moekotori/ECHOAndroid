import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart' show mergeSort;

import '../lyrics/formats/lyrics_parser.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyric_sidecars.dart';

Future<List<LyricLine>> loadPcLyrics(
  CompanionSession session,
  String trackId, {
  void Function()? onInstrumental,
}) async {
  try {
    final response = await session.catalog.lyrics(trackId);
    if (response?['kind'] == 'instrumental') onInstrumental?.call();
    return pcLyricsFromResponse(response);
  } on Exception {
    return [];
  }
}

/// 把 Echo Link 歌词响应（与 PC 歌词覆盖文件同形）转成歌词行。
List<LyricLine> pcLyricsFromResponse(Map<String, Object?>? response) {
  final plain = response?['kind'] == 'plain';
  if (!plain && response?['kind'] != 'synced') return [];
  final offset = (response?['offsetMs'] as num?)?.round() ?? 0;
  // 不用 1 << 53 做上限：网页上位移按 32 位算，结果是 0，所有行都会落到 0:00。
  Duration time(num milliseconds) =>
      Duration(milliseconds: math.max(0, milliseconds.round() + offset));
  final lines = <LyricLine>[];
  void addLine(Map line, {bool background = false}) {
    final at = line['timeMs'];
    if (line['text'] case final String text when plain || at is num) {
      List<LyricWord> wordsFor(String key) => [
        if (!plain)
          for (final word in (line[key] as List? ?? const []).take(1024))
            if (word case {
              'startMs': final num start,
              'text': final String text,
            })
              LyricWord(
                time(start),
                text,
                end: switch (word['endMs']) {
                  final num end => time(end),
                  _ => null,
                },
              ),
      ];
      lines.add(
        LyricLine(
          plain ? LyricLine.untimed : time(at as num),
          text,
          end: switch (plain ? null : line['endMs']) {
            final num end => time(end),
            _ => null,
          },
          background: background,
          speaker: (line['agentId'] ?? line['agentName']) as String?,
          words: LyricWord.alignToText(text, wordsFor('words')),
          romanizationWords: LyricWord.alignToText(
            line['romanization'] as String? ?? '',
            wordsFor('romanizationWords'),
          ),
          translation: line['translation'] as String?,
          romanization: line['romanization'] as String?,
          alternates: [
            for (final raw in (line['alternateTexts'] as List? ?? const []))
              ?LyricAlternate.fromMap(raw),
            if (line['kana'] case final String kana when kana.isNotEmpty)
              LyricAlternate('kana', kana),
          ],
        ),
      );
    }
    if (!background) {
      for (final voice
          in (line['backgroundVocals'] as List? ?? const []).whereType<Map>()) {
        addLine(voice, background: true);
      }
    }
  }

  for (final line
      in (response?['lines'] as List? ?? const []).whereType<Map>()) {
    addLine(line);
  }
  if (!lines.any((line) => line.text.trim().isNotEmpty)) {
    if (plain && response?['plainText'] is String) {
      return LyricsParser.parsePlain(response!['plainText'] as String).lines;
    }
    if (response?['syncedText'] case final String text when !plain) {
      final parsed = LyricsParser.parse(text);
      return [
        for (final line in parsed.lines)
          line.retimed((d) => time(d.inMilliseconds)),
      ];
    }
  }
  mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
  return dropBorrowedCompanions(lines);
}
