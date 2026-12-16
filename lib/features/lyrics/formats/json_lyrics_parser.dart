import 'dart:convert';

import '../lyric_line.dart';
import '../lyric_sidecars.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// JSON 歌词：带 `lines` 数组的行列表（ECHO 导出、逐字 `words`），或网易云、LRCLIB
/// 一类接口返回的外壳（`lrc`/`yrc`/`syncedLyrics`/`plainLyrics`，翻译在 `tlyric`）。
/// 移植自 ECHOAndroid `EchoJsonLyricsParser`（AGPL-3.0）。
abstract final class JsonLyricsParser {
  static final _key = RegExp(
    r'"(?:lines|lyrics|lrc|yrc|syncedLyrics|plainLyrics)"\s*:',
  );

  static bool looksLike(String t) {
    final s = t.trimLeft();
    return (s.startsWith('{') || s.startsWith('[')) && _key.hasMatch(s) ||
        s.startsWith('[{');
  }

  /// [nested] 解析外壳里嵌的 LRC/YRC 文本，由调度器传入，避免循环依赖。
  static ParsedLyrics parse(
    String text, {
    required ParsedLyrics Function(String raw, String fileName) nested,
    required ParsedLyrics Function(String raw) plain,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw LyricsFormatException(LyricsFormat.json, e.message);
    }
    final root = decoded is List ? {'lines': decoded} : decoded;
    if (root is! Map) {
      throw const LyricsFormatException(LyricsFormat.json, 'Not an object');
    }
    final payload = root['lyrics'] is Map ? root['lyrics'] as Map : root;
    if (payload['lines'] case final List rows) {
      final lines = _rows(rows);
      if (lines.isEmpty || lines.any((line) => !line.at.isNegative)) {
        return ParsedLyrics(
          format: LyricsFormat.json,
          lines: [
            for (final line in lines)
              line.at.isNegative ? line.copyWith(at: Duration.zero) : line,
          ]..sort((a, b) => a.at.compareTo(b.at)),
        );
      }
      return ParsedLyrics(format: LyricsFormat.plain, lines: lines);
    }

    ParsedLyrics? embedded(String key) {
      final v = payload[key] ?? root[key];
      final raw = v is Map ? v['lyric'] : v;
      if (raw is! String || raw.trim().isEmpty) return null;
      if (key != 'plainLyrics' && looksLike(raw)) return null;
      try {
        final parsed = key == 'plainLyrics'
            ? plain(raw)
            : nested(raw, key == 'yrc' ? 'lyrics.yrc' : 'lyrics.lrc');
        return parsed.lines.any((line) => line.text.trim().isNotEmpty)
            ? parsed
            : null;
      } on LyricsFormatException {
        return null;
      }
    }

    ParsedLyrics? primary;
    ParsedLyrics? untimed;
    for (final key in ['yrc', 'lrc', 'syncedLyrics']) {
      final parsed = embedded(key);
      if (parsed == null) continue;
      if (parsed.synced) {
        primary = parsed;
        break;
      }
      untimed ??= parsed;
    }
    primary ??= embedded('plainLyrics') ?? untimed;
    if (primary == null) {
      throw const LyricsFormatException(
        LyricsFormat.json,
        'Unrecognized JSON lyric structure',
      );
    }
    final translated = embedded('ytlrc') ?? embedded('tlyric');
    final romanized = embedded('yromalrc') ?? embedded('romalrc');
    final translation = alignLyricCompanion(
      primary.lines,
      translated?.lines ?? const [],
      500,
    );
    final romanization = alignLyricCompanion(
      primary.lines,
      romanized?.lines ?? const [],
      500,
    );
    return ParsedLyrics(
      format: primary.format,
      metadata: primary.metadata,
      lines: [
        for (final (index, l) in primary.lines.indexed)
          l.copyWith(
            translation: translation[index],
            romanization: romanization[index],
          ),
      ],
    );
  }

  static List<LyricLine> _rows(List rows) {
    final lines = <LyricLine>[];
    void add(Map row, {bool background = false}) {
      if (lines.length == 10000) return;
      final words = <LyricWord>[
        if (row['words'] case final List ws)
          for (final w in ws.take(1024))
            if (w is Map)
              if (_ms(w, const ['startMs', 'start', 'startTimeMs'])
                  case final s?)
                if ((w['text'] ?? w['word']) case final String t)
                  LyricWord(
                    ms(s),
                    t,
                    end: switch (_ms(w, const ['endMs', 'end', 'endTimeMs'])) {
                      final e? when e >= s => ms(e),
                      _ => null,
                    },
                  ),
      ];
      final text = switch (row['text']) {
        final String t when t.trim().isNotEmpty => t,
        _ =>
          row['words'] is String
              ? row['words'] as String
              : words.map((w) => w.text).join(),
      };
      if (text.trim().isEmpty) return;
      final start =
          _ms(row, const ['timeMs', 'startMs', 'start', 'startTimeMs']) ??
          words.firstOrNull?.start.inMilliseconds;
      final tr = row['translation'], ro = row['romanization'];
      final translation = tr is String && tr.isNotEmpty ? tr : null;
      final romanization = ro is String && ro.isNotEmpty ? ro : null;
      final alternates = [
        if (row['alternateTexts'] case final List values)
          for (final value in values.take(64)) ?LyricAlternate.fromMap(value),
        if (row['kana'] case final String kana when kana.isNotEmpty)
          LyricAlternate('kana', kana),
      ];
      final end = _ms(row, const ['endMs', 'end', 'endTimeMs']);
      final lineEnd = start != null && end != null && end > start
          ? ms(end)
          : null;
      final speaker = row['speakerId'] ?? row['agentId'] ?? row['speaker'];
      final at = start == null ? LyricLine.untimed : ms(start);
      lines.add(
        LyricLine(
          at,
          text,
          words: LyricWord.alignToText(text, words),
          end: lineEnd,
          speaker: speaker is String ? speaker : null,
          background: background || row['background'] == true,
          translation: translation,
          romanization: romanization,
          alternates: alternates,
        ),
      );
    }

    for (final row in rows.take(10000).whereType<Map>()) {
      add(row);
      if (row['backgroundVocals'] case final List voices) {
        for (final voice in voices.take(8).whereType<Map>()) {
          add(voice, background: true);
        }
      }
    }
    return lines;
  }

  static int? _ms(Map m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num && v.isFinite) return safeMs(v.toDouble());
      if (v is String) {
        final n = int.tryParse(v);
        if (n != null) return n;
      }
    }
    return null;
  }
}
