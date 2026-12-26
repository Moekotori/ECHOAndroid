import 'dart:convert';

import 'package:flutter/foundation.dart' show mergeSort;

import '../lyric_line.dart';
import '../lyric_sidecars.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';
import 'segmented_caption.dart';

/// JSON 歌词：带 `lines` 数组的行列表（ECHO 导出、逐字 `words`），或网易云、LRCLIB
/// 一类接口返回的外壳（`lrc`/`yrc`/`syncedLyrics`/`plainLyrics`，翻译在 `tlyric`）。
/// 移植自 ECHOAndroid `EchoJsonLyricsParser`（AGPL-3.0）。
abstract final class JsonLyricsParser {
  static final _key = RegExp(
    r'"(?:lines|lyrics|lrc|yrc|qrc|syncedLyrics|plainLyrics|events|body)"\s*:',
  );

  static final _array = RegExp(r'^\[\s*\{');

  static bool looksLike(String t) {
    final s = t.trimLeft();
    return (s.startsWith('{') || s.startsWith('[')) && _key.hasMatch(s) ||
        _array.hasMatch(s);
  }

  /// 网易云 LRC / YRC 文件开头可有多行独立的署名 JSON。
  static LyricLine? credit(String row) {
    if (!row.startsWith('{') || !row.contains('"tx"')) return null;
    try {
      if (jsonDecode(row) case {'t': final int at, 'c': final List spans}) {
        final value = [
          for (final span in spans)
            if (span case {'tx': final String text}) text,
        ].join().trim();
        if (value.isNotEmpty) {
          return LyricLine(at < 0 ? LyricLine.untimed : ms(at), value);
        }
      }
    } on FormatException {
      // 损坏的署名不能阻止后面的逐字正文解析。
    }
    return null;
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
    if (root['lines'] == null && root['lyrics'] == null) {
      if (root['events'] case final List rows) {
        final lines = <LyricLine>[];
        for (final event in rows.take(10000)) {
          if (event case {'tStartMs': final num at, 'segs': final List parts}) {
            if (!at.isFinite || parts.length > 2000) continue;
            final line = segmentedCaption(
              at.round(),
              _ms(event, const ['dDurationMs']),
              [
                for (final part in parts)
                  if (part case {'utf8': final String text})
                    (text, _ms(part, const ['tOffsetMs'])),
              ],
            );
            if (line != null) lines.add(line);
          }
        }
        mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
        return ParsedLyrics(format: LyricsFormat.json3, lines: lines);
      }
      if (root['body'] case final List rows) {
        final lines = [
          for (final entry in rows.take(10000))
            if (entry case {
              'from': final num start,
              'to': final num end,
              'content': final String value,
            })
              if (start >= 0 && end > start && end <= 360000)
                LyricLine(
                  ms((start * 1000).round()),
                  value,
                  end: ms((end * 1000).round()),
                ),
        ];
        mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
        return ParsedLyrics(format: LyricsFormat.bcc, lines: lines);
      }
    }
    final payload = root['lyrics'] is Map ? root['lyrics'] as Map : root;
    final rowData = payload['lines'] ?? payload['lyrics'];
    if (rowData case final List rows when rows.isNotEmpty) {
      final value = _ms(payload, const ['offsetMs'], signed: true) ?? 0;
      final offset = root['schema'] == 'echo.lyrics' && root['version'] == 1
          ? -value
          : value;
      final lines = _rows(rows, offset);
      if (lines.isEmpty || lines.any((line) => !line.at.isNegative)) {
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].at.isNegative) {
            lines[i] = lines[i].copyWith(at: Duration.zero);
          }
        }
        mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
        return ParsedLyrics(format: LyricsFormat.json, lines: lines);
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
            : nested(raw, switch (key) {
                'yrc' => 'lyrics.yrc',
                'qrc' => 'lyrics.qrc',
                _ => 'lyrics.lrc',
              });
        return parsed.lines.any((line) => line.text.trim().isNotEmpty)
            ? parsed
            : null;
      } on LyricsFormatException {
        return null;
      }
    }

    ParsedLyrics? primary;
    ParsedLyrics? untimed;
    for (final key in ['yrc', 'qrc', 'lrc', 'syncedLyrics', 'lyrics']) {
      final parsed = embedded(key);
      if (parsed == null) continue;
      if (parsed.synced) {
        primary = parsed;
        break;
      }
      untimed ??= parsed;
    }
    primary ??= embedded('plainLyrics') ?? untimed;
    if (primary == null && rowData is List && rowData.isEmpty) {
      return const ParsedLyrics.empty();
    }
    if (primary == null) {
      throw const LyricsFormatException(
        LyricsFormat.json,
        'Unrecognized JSON lyric structure',
      );
    }
    final translated =
        embedded('ytlrc') ??
        embedded('tlyric') ??
        embedded('translationLyrics');
    final romanized =
        embedded('yromalrc') ??
        embedded('romalrc') ??
        embedded('romanizationLyrics');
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

  static List<LyricLine> _rows(List rows, int offset) {
    final lines = <LyricLine>[];
    Duration time(int value) => ms(value + offset);
    LyricLine? add(Map row, {bool background = false, LyricLine? parent}) {
      if (lines.length == 10000) return null;
      List<LyricWord> wordsFor(String key) => <LyricWord>[
        if (row[key] case final List ws)
          for (final w in ws.take(1024))
            if (w is Map)
              if (_ms(w, const ['startMs', 'start', 'startTimeMs', 'start_ms'])
                  case final s?)
                if ((w['text'] ?? w['word']) case final String t)
                  LyricWord(
                    time(s),
                    t,
                    end: switch (_ms(w, const [
                      'endMs',
                      'end',
                      'endTimeMs',
                      'end_ms',
                    ])) {
                      final e? when e >= s => time(e),
                      _ => null,
                    },
                  ),
      ];
      final words = wordsFor('words');
      final text = switch (row['text']) {
        final String t when t.trim().isNotEmpty => t,
        _ =>
          row['words'] is String
              ? row['words'] as String
              : words.map((w) => w.text).join(),
      };
      if (text.trim().isEmpty) return null;
      final start = _ms(row, const [
        'timeMs',
        'startMs',
        'start',
        'startTimeMs',
        'start_ms',
      ]);
      final at = start != null
          ? time(start)
          : words.firstOrNull?.start ?? parent?.at ?? LyricLine.untimed;
      final tr = row['translation'], ro = row['romanization'];
      final translation = tr is String && tr.isNotEmpty ? tr : null;
      final romanization = ro is String && ro.isNotEmpty ? ro : null;
      final alternates = [
        if (row['alternateTexts'] ?? row['alternates'] case final List values)
          for (final value in values.take(64)) ?LyricAlternate.fromMap(value),
        if (row['kana'] case final String kana when kana.isNotEmpty)
          LyricAlternate('kana', kana),
      ];
      final end = _ms(row, const ['endMs', 'end', 'endTimeMs', 'end_ms']);
      final until = end != null && time(end) > at
          ? time(end)
          : parent == null
          ? null
          : words.lastOrNull?.end ?? parent.end;
      final speaker =
          row['speakerId'] ??
          row['agentId'] ??
          row['speaker'] ??
          row['agentName'];
      final line = LyricLine(
        at,
        text,
        words: LyricWord.alignToText(text, words),
        end: until != null && until > at ? until : null,
        speaker: speaker is String ? speaker : parent?.speaker,
        background:
            background ||
            row['background'] == true ||
            row['isBackground'] == true,
        translation: translation,
        romanization: romanization,
        romanizationWords: LyricWord.alignToText(
          romanization ?? '',
          wordsFor('romanizationWords'),
        ),
        alternates: alternates,
      );
      lines.add(line);
      return line;
    }

    for (final row in rows.take(10000).whereType<Map>()) {
      final parent = add(row);
      if (row['backgroundVocals'] case final List voices) {
        for (final voice in voices.take(8).whereType<Map>()) {
          add(voice, background: true, parent: parent);
        }
      }
    }
    return lines;
  }

  static int? _ms(Map m, List<String> keys, {bool signed = false}) {
    for (final k in keys) {
      final raw = m[k];
      final value = raw is num
          ? raw
          : raw is String
          ? num.tryParse(raw)
          : null;
      if (value == null || !value.isFinite || (!signed && value < 0)) continue;
      return value.clamp(-maxLyricsMs, maxLyricsMs).round();
    }
    return null;
  }
}
