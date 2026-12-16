import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:flutter/foundation.dart' show mergeSort;

import '../lyrics/formats/lyrics_parser.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyric_sidecars.dart';

Future<List<LyricLine>> loadPcLyrics(
  CompanionSession session,
  String trackId,
) async {
  try {
    return pcLyricsFromResponse(await session.catalog.lyrics(trackId));
  } on Exception {
    return [];
  }
}

/// 把 Echo Link 歌词响应（与 PC 歌词覆盖文件同形）转成歌词行。
List<LyricLine> pcLyricsFromResponse(Map<String, Object?>? response) {
  if (response case {'kind': 'plain', 'plainText': final String text}) {
    return LyricsParser.parsePlain(text).lines;
  }
  if (response?['kind'] != 'synced') return [];
  final offset = (response?['offsetMs'] as num?)?.round() ?? 0;
  // 不用 1 << 53 做上限：网页上位移按 32 位算，结果是 0，所有行都会落到 0:00。
  Duration time(num milliseconds) =>
      Duration(milliseconds: math.max(0, milliseconds.round() + offset));
  final lines = <LyricLine>[];
  void addLine(Map line, {bool background = false}) {
    if (line case {'timeMs': final num start, 'text': final String text}) {
      final words = [
        for (final word in (line['words'] as List? ?? const []))
          if (word case {'startMs': final num start, 'text': final String text})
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
          time(start),
          text,
          end: switch (line['endMs']) {
            final num end => time(end),
            _ => null,
          },
          background: background,
          speaker: (line['agentId'] ?? line['agentName']) as String?,
          words: words.map((word) => word.text).join() == text ? words : [],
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
  mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
  return dropBorrowedCompanions(lines);
}
