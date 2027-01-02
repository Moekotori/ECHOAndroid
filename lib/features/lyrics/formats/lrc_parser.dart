import 'dart:convert';

import '../lyric_line.dart';

/// 解析结果：按时间排好的行、`[ti:]` 等标签和文件里的 `[offset:]`。
class LrcDocument {
  const LrcDocument({
    required this.lines,
    this.metadata = const {},
    this.offset = Duration.zero,
    this.originalStarts = const [],
  });

  final List<LyricLine> lines;

  /// 标签名一律小写，例如 `ti`、`ar`、`offset`。
  final Map<String, String> metadata;

  /// 文件里的 `[offset:]` 已应用到时间轴。正值表示歌词提前。
  final Duration offset;

  /// Start times before the file offset, in the same order as [lines].
  final List<int> originalStarts;

  /// 至少一行带逐字时间（增强 LRC）。
  bool get enhanced => lines.any((l) => l.hasWords);
}

/// LRC 与增强 LRC（行内 `<mm:ss.xx>` 逐字时间）解析。
///
/// 移植自 ECHOAndroid `core/lyrics/.../EchoLrcParser.kt`
/// （`third_party/echoandroid` 子模块 2f3cdfcf，AGPL-3.0）：
/// - 一行多个时间标签时复制成多行，逐字时间随行平移；
/// - 同一时间的多行：第一行为正文，其后两行依次为翻译、罗马音；
/// - `[offset:n]` 在文件任何位置生效，正值让歌词提前 n 毫秒，限制在 ±10 分钟；
/// - 只有时间标签的空行保留为空行，用来结束上一句（间奏）；
/// - 行内第一个逐字标签之前的文字从行首开始，空白词丢弃。
///
/// 与原版的差别：最后一个词末尾的空白去掉，保证各词拼起来等于整行文字。
abstract final class LrcParser {
  static final _metadata = RegExp(r'^\[([A-Za-z][\w-]*):(.*)\]$');
  static final _lineTime = RegExp(
    r'[ \t]*\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]',
  );
  static final _lineStart = RegExp(
    r'^[ \t]*\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]',
    multiLine: true,
  );
  static final _wordTime = RegExp(
    r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?(?:,\d+)?>',
  );
  static final _span = RegExp(
    r'</?span(?=[\s/>])[^<>]*>',
    caseSensitive: false,
  );
  static final _spanTime = RegExp(
    r'''\b(begin|end)\s*=\s*(["'])([^"']+)\2''',
    caseSensitive: false,
  );

  static bool looksLike(String text) => _lineStart.hasMatch(text);

  static int? leadingTime(String row) {
    final match = _lineTime.matchAsPrefix(row);
    return match == null ? null : _ms(match);
  }

  static LrcDocument parse(String raw) {
    final rows = LineSplitter.split(
      raw.replaceAll('﻿', ''),
    ).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();

    final metadata = <String, String>{};
    final offsetMs = -(_fileOffset(rows) ?? 0);
    final parsed = <_Parsed>[];

    for (final row in rows) {
      final times = <int>[];
      var cursor = 0;
      while (true) {
        final match = _lineTime.matchAsPrefix(row, cursor);
        if (match == null) break;
        times.add(_ms(match));
        cursor = match.end;
      }
      if (times.isEmpty) {
        final meta = _metadata.firstMatch(row);
        if (meta != null) {
          metadata[meta[1]!.trim().toLowerCase()] = meta[2]!.trim();
        }
        continue;
      }
      final ends = <int, int>{};
      final first = times.first;
      final source = row.substring(cursor).trim();
      var content = _normalizeSpans(source, ends);
      final firstWord = _wordTime.firstMatch(content);
      if (firstWord != null &&
          content.substring(0, firstWord.start).trim().isNotEmpty) {
        final wordStart = _ms(firstWord);
        content =
            '${_wordMarker(first < wordStart ? first : wordStart)}$content';
      }
      final words = _words(content, ends);
      final text = words.isNotEmpty
          ? words.map((w) => w.text).join()
          : content.replaceAll(_wordTime, '').trim();
      for (final at in times) {
        parsed.add(
          _Parsed(
            order: parsed.length,
            at: at,
            text: text,
            words: _shift(words, offsetMs + at - first),
          ),
        );
      }
    }

    // 按时间排序，同一时间保持文件中的先后。
    parsed.sort(
      (a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.order - b.order,
    );
    var romajiFirst = false;
    for (var i = 0; i + 2 < parsed.length; i++) {
      if ((i == 0 || parsed[i - 1].at != parsed[i].at) &&
          parsed[i].at == parsed[i + 2].at &&
          LyricLine.readingFirst(
            parsed[i].text,
            parsed[i + 1].text,
            parsed[i + 2].text,
          )) {
        romajiFirst = true;
        break;
      }
    }
    final lines = <LyricLine>[];
    final originalStarts = <int>[];
    for (var i = 0; i < parsed.length;) {
      final start = parsed[i].at;
      final extra = <String>[];
      final extraWords = <List<LyricWord>>[];
      _Parsed? main;
      var j = i;
      for (; j < parsed.length && parsed[j].at == start; j++) {
        final row = parsed[j];
        if (row.text.isEmpty) continue;
        if (main == null) {
          main = row;
        } else if (extra.length < 10) {
          extra.add(row.text);
          extraWords.add(row.words);
        }
      }
      final alternates = [
        for (var index = 2; index < extra.length; index++)
          LyricAlternate(
            'translation',
            extra[index],
            language: 'und-x-lrc${index + 2}',
          ),
      ];
      final primary = main ?? parsed[i];
      final at = Duration(milliseconds: _clamp(start + offsetMs));
      final swap = LyricLine.readingFirst(
        primary.text,
        extra.firstOrNull,
        extra.elementAtOrNull(1),
        sameOrderInJapaneseRows: romajiFirst,
      );
      final translation = extra.elementAtOrNull(swap ? 1 : 0);
      final romanization = extra.elementAtOrNull(swap ? 0 : 1);
      final reading =
          extraWords.elementAtOrNull(swap ? 0 : 1) ?? const <LyricWord>[];
      lines.add(
        primary.words.isNotEmpty
            ? LyricLine.timed(
                at,
                primary.words,
                translation: translation,
                untaggedLrcPair: extra.length == 1,
                romanization: romanization,
                alternates: alternates,
                romanizationWords: reading,
              )
            : LyricLine(
                at,
                primary.text,
                translation: translation,
                untaggedLrcPair: extra.length == 1,
                romanization: romanization,
                alternates: alternates,
                romanizationWords: reading,
              ),
      );
      originalStarts.add(start);
      i = j;
    }

    return LrcDocument(
      lines: lines,
      metadata: metadata,
      offset: Duration(milliseconds: -offsetMs),
      originalStarts: originalStarts,
    );
  }

  /// 文件里第一个能读出数字的 `[offset:]`，单位毫秒。
  static int? _fileOffset(List<String> rows) {
    for (final row in rows) {
      final m = _metadata.firstMatch(row);
      if (m == null || m[1]!.toLowerCase() != 'offset') continue;
      final v = int.tryParse(m[2]!.trim());
      if (v != null) return v.clamp(-600000, 600000);
    }
    return null;
  }

  static String _normalizeSpans(String content, Map<int, int> ends) =>
      content.replaceAllMapped(_span, (tag) {
        final attrs = {
          for (final field in _spanTime.allMatches(tag[0]!))
            field[1]!.toLowerCase(): field[3]!,
        };
        final start = _spanMs(attrs['begin']);
        if (start == null) return '';
        final end = _spanMs(attrs['end']);
        if (end != null && end > start) ends[start] = end;
        return _wordMarker(start);
      });

  static String _wordMarker(int start) =>
      '<${start ~/ 60000}:${start ~/ 1000 % 60}.${(start % 1000).toString().padLeft(3, '0')}>';

  static int? _spanMs(String? text) {
    if (text == null) return null;
    text = text.trim();
    final clock = _wordTime.matchAsPrefix('<$text>');
    if (clock != null && clock.end == text.length + 2) return _ms(clock);
    final parts = text.split(':');
    final hours = parts.length == 3 ? int.tryParse(parts.first) : null;
    if (hours != null && hours >= 0 && hours <= 16) {
      final rest = _wordTime.matchAsPrefix('<${parts[1]}:${parts[2]}>');
      if (rest != null && rest.end == parts[1].length + parts[2].length + 3) {
        return hours * 3600000 + _ms(rest);
      }
    }
    final ms = text.endsWith('ms')
        ? double.tryParse(text.substring(0, text.length - 2))
        : (double.tryParse(
                    text.endsWith('s')
                        ? text.substring(0, text.length - 1)
                        : text,
                  ) ??
                  double.nan) *
              1000;
    return ms != null && ms.isFinite && ms >= 0 && ms < 60000000
        ? ms.round()
        : null;
  }

  static List<LyricWord> _words(String content, Map<int, int> ends) {
    final tags = _wordTime.allMatches(content).toList();
    final words = <LyricWord>[];
    for (var i = 0; i < tags.length; i++) {
      final next = i + 1 < tags.length ? tags[i + 1] : null;
      final chunk = content.substring(
        tags[i].end,
        next?.start ?? content.length,
      );
      if (words.isNotEmpty && chunk.isNotEmpty && chunk.trim().isEmpty) {
        final previous = words.removeLast();
        words.add(
          LyricWord(previous.start, previous.text + chunk, end: previous.end),
        );
        continue;
      }
      final text = words.isEmpty ? chunk.trimLeft() : chunk;
      if (text.trim().isEmpty) continue;
      final start = _ms(tags[i]);
      final bounded = [if (next != null) _ms(next), ?ends[start]]
          .where((end) => end > start)
          .fold<int?>(null, (a, b) => a == null || b < a ? b : a);
      words.add(
        LyricWord(
          Duration(milliseconds: start),
          text,
          end: bounded == null ? null : Duration(milliseconds: bounded),
        ),
      );
    }
    if (words.isNotEmpty) {
      final last = words.removeLast();
      words.add(LyricWord(last.start, last.text.trimRight(), end: last.end));
    }
    return words;
  }

  static List<LyricWord> _shift(List<LyricWord> words, int deltaMs) {
    if (deltaMs == 0) return words;
    Duration move(Duration d) =>
        Duration(milliseconds: _clamp(d.inMilliseconds + deltaMs));
    return [
      for (final w in words)
        LyricWord(
          move(w.start),
          w.text,
          end: w.end == null ? null : move(w.end!),
        ),
    ];
  }

  static int _clamp(int ms) => ms < 0 ? 0 : ms;

  /// 分、秒和可选的小数：一位按十分之一秒，两位按百分之一秒，三位按毫秒。
  static int _ms(Match m) {
    final minutes = int.parse(m[1]!);
    final seconds = int.parse(m[2]!);
    final f = m[3] ?? '';
    final millis = switch (f.length) {
      0 => 0,
      1 => int.parse(f) * 100,
      2 => int.parse(f) * 10,
      _ => int.parse(f),
    };
    return minutes * 60000 + seconds * 1000 + millis;
  }
}

class _Parsed {
  const _Parsed({
    required this.order,
    required this.at,
    required this.text,
    required this.words,
  });

  final int order;
  final int at;
  final String text;
  final List<LyricWord> words;
}
