import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// 字幕类格式：每段一个起止时间。移植自 ECHOAndroid 的 SRT、`EchoVttParser`、
/// `EchoSbvParser`、`EchoSamiParser`（`third_party/echoandroid`，AGPL-3.0）。
abstract final class SubtitleParsers {
  static final _srtTiming = RegExp(
    r'^((?:\d{1,3}:)?\d{1,2}:\d{2}[,.]\d{1,3})\s*-->\s*((?:\d{1,3}:)?\d{1,2}:\d{2}[,.]\d{1,3})',
  );
  static const _vttClock = r'(?:\d{1,3}:)?\d{2}:\d{2}\.\d{3}';
  static final _vttTiming = RegExp('^($_vttClock)\\s*-->\\s*($_vttClock)');
  static final _vttStamp = RegExp('<($_vttClock)>');
  static final _sbvTiming = RegExp(
    r'^(\d{1,3}:\d{2}:\d{2}\.\d{1,3}),\s*(\d{1,3}:\d{2}:\d{2}\.\d{1,3})$',
  );

  static bool looksLikeSrt(String t) =>
      t.split('\n').any((r) => _srtTiming.hasMatch(r.trim()));
  static bool looksLikeVtt(String t) => t.trimLeft().startsWith('WEBVTT');
  static bool looksLikeSbv(String t) =>
      t.split('\n').any((r) => _sbvTiming.hasMatch(r.trim()));
  static bool looksLikeSami(String t) => t.toLowerCase().contains('<sami');

  static ParsedLyrics srt(String text) {
    final lines = <LyricLine>[];
    for (final rows in textBlocks(text)) {
      final header = rows.indexWhere((r) => _srtTiming.hasMatch(r.trim()));
      if (header < 0 || header > 1) continue;
      final m = _srtTiming.firstMatch(rows[header].trim())!;
      final start = parseClockMs(m[1]!), end = parseClockMs(m[2]!);
      if (end <= start) continue;
      final body = decodeEntities(
        rows
            .skip(header + 1)
            .map((r) => stripTags(r).trim())
            .where((r) => r.isNotEmpty)
            .join('\n'),
      );
      if (body.isEmpty) continue;
      lines.add(LyricLine(ms(start), body, end: ms(end)));
    }
    return ParsedLyrics(format: LyricsFormat.srt, lines: _sorted(lines));
  }

  static ParsedLyrics vtt(String text) {
    final lines = <LyricLine>[];
    for (final rows in textBlocks(text)) {
      final first = rows.first.trim();
      if (first.startsWith('NOTE') ||
          first == 'STYLE' ||
          first == 'REGION' ||
          first.startsWith('WEBVTT')) {
        continue;
      }
      final header = rows.indexWhere((r) => _vttTiming.hasMatch(r.trim()));
      if (header < 0 || header > 1) continue;
      final m = _vttTiming.firstMatch(rows[header].trim())!;
      final start = parseClockMs(m[1]!), end = parseClockMs(m[2]!);
      if (end <= start) continue;
      final raw = rows.skip(header + 1).join('\n').trim();
      final body = decodeEntities(stripTags(raw));
      if (body.trim().isEmpty) continue;
      final words = _vttWords(raw, start, end);
      lines.add(
        words.isEmpty || words.map((w) => w.text).join() != body
            ? LyricLine(ms(start), body, end: ms(end))
            : LyricLine.timed(ms(start), words, end: ms(end)),
      );
    }
    return ParsedLyrics(format: LyricsFormat.vtt, lines: _sorted(lines));
  }

  /// VTT 行内 `<00:01.500>` 卡拉 OK 时间。
  static List<LyricWord> _vttWords(String raw, int start, int end) {
    final marks = _vttStamp.allMatches(raw).toList();
    if (marks.isEmpty) return const [];
    final words = <LyricWord>[];
    var cursor = 0, from = start;
    for (final mark in marks) {
      final to = parseClockMs(mark[1]!);
      if (to < from || to >= end || (to == from && cursor > 0)) return const [];
      final chunk = decodeEntities(
        stripTags(raw.substring(cursor, mark.start)),
      );
      if (chunk.isNotEmpty) words.add(LyricWord(ms(from), chunk, end: ms(to)));
      from = to;
      cursor = mark.end;
    }
    final tail = decodeEntities(stripTags(raw.substring(cursor)));
    if (tail.isNotEmpty) words.add(LyricWord(ms(from), tail, end: ms(end)));
    return words;
  }

  static ParsedLyrics sbv(String text) {
    final lines = <LyricLine>[];
    for (final rows in textBlocks(text)) {
      final m = _sbvTiming.firstMatch(rows.first.trim());
      if (m == null) continue;
      final start = parseClockMs(m[1]!), end = parseClockMs(m[2]!);
      final body = decodeEntities(stripTags(rows.skip(1).join('\n'))).trim();
      if (body.isEmpty || end <= start) continue;
      lines.add(LyricLine(ms(start), body, end: ms(end)));
    }
    return ParsedLyrics(format: LyricsFormat.sbv, lines: _sorted(lines));
  }

  static final _sync = RegExp(
    r'''<sync\b[^>]*\bstart\s*=\s*["']?(\d+)["']?[^>]*>''',
    caseSensitive: false,
  );
  static final _paragraph = RegExp(
    r'<p\b([^>]*)>(.*?)(?=<p\b|</body\s*>|</sami\s*>|$)',
    caseSensitive: false,
    dotAll: true,
  );
  static final _class = RegExp(
    r'''\bclass\s*=\s*["']?([^\s"'>]+)''',
    caseSensitive: false,
  );

  /// SAMI 接近 HTML，段落结束标签常省略。第一段出现的语言类为正文，其余为翻译。
  static ParsedLyrics sami(String text) {
    final marks = _sync.allMatches(text).toList();
    String? primaryClass;
    var established = false;
    final lines = <LyricLine>[];
    for (var i = 0; i < marks.length; i++) {
      final start = int.tryParse(marks[i][1]!);
      if (start == null) continue;
      final body = text.substring(
        marks[i].end,
        i + 1 < marks.length ? marks[i + 1].start : text.length,
      );
      final paragraphs = [
        for (final p in _paragraph.allMatches(body))
          (
            _class.firstMatch(p[1]!)?[1]?.toLowerCase(),
            decodeEntities(stripTags(p[2]!)).trim(),
          ),
      ];
      if (!established) {
        final first = paragraphs.where((p) => p.$2.isNotEmpty).firstOrNull;
        if (first == null) continue;
        primaryClass = first.$1;
        established = true;
      }
      String join(bool primary) => paragraphs
          .where((p) => (p.$1 == primaryClass) == primary && p.$2.isNotEmpty)
          .map((p) => p.$2)
          .join('\n');
      final main = join(true);
      if (main.isEmpty) continue;
      final other = join(false);
      lines.add(
        LyricLine(ms(start), main, translation: other.isEmpty ? null : other),
      );
    }
    return ParsedLyrics(format: LyricsFormat.sami, lines: _sorted(lines));
  }

  static List<LyricLine> _sorted(List<LyricLine> l) =>
      l..sort((a, b) => a.at.compareTo(b.at));
}
