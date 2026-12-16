import 'dart:convert';

import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// `[行开始,行时长]` 开头的逐字格式：
/// - YRC：`(词开始,词时长,0)词`，时间是全曲绝对时间；
/// - QRC：`词(词开始,词时长)`，时间在词之后，绝对或相对行首都有人写；
/// - KRC（已解密的文本）：`<相对行首,时长,0>词`，`[language:]` 里带翻译。
///
/// 移植自 ECHOAndroid `EchoLyricsParser.parseLineDurationLyrics`（AGPL-3.0）。
abstract final class LineDurationParser {
  static final _line = RegExp(r'^\[(\d{1,8}),(\d{1,8})\](.*)$');
  static final _meta = RegExp(r'^\[([A-Za-z][\w-]*):(.*)\]$');
  static final _qrcTime = RegExp(r'\((\d{1,8}),(\d{1,8})(?:,\d+)?\)');
  static final _krcWord = RegExp(r'<\d+,\d+(?:,\d+)?>');
  static final _durationWord = RegExp(
    r'(?:\((\d{1,8}),(\d{1,8})(?:,\d+)?\)|<(\d{1,8}),(\d{1,8})(?:,\d+)?>)',
  );

  static bool looksLike(String text) =>
      text.split('\n').any((r) => _line.hasMatch(r.trim()));

  static ParsedLyrics parse(String text, {String? fileName}) {
    final name = fileName?.toLowerCase() ?? '';
    final rows = text
        .split('\n')
        .map((r) => r.trim())
        .where((r) => r.isNotEmpty)
        .toList();
    final qrc =
        name.endsWith('.qrc') ||
        rows.any((r) {
          final body = _line.firstMatch(r)?[3];
          if (body == null) return false;
          final first = _durationWord.firstMatch(body);
          return _qrcTime.hasMatch(body) && first != null && first.start != 0;
        });
    final krc =
        !qrc &&
        (name.endsWith('.krc') ||
            rows.any(
              (r) =>
                  _line.firstMatch(r)?[3]?.trimLeft().startsWith('<') ?? false,
            ));
    final metadata = <String, String>{};
    final lines = <LyricLine>[];
    for (final row in rows) {
      final meta = _meta.firstMatch(row);
      if (meta != null && !_line.hasMatch(row)) {
        metadata[meta[1]!.trim().toLowerCase()] = meta[2]!.trim();
        continue;
      }
      final m = _line.firstMatch(row);
      if (m == null) continue;
      final start = int.parse(m[1]!), duration = int.parse(m[2]!);
      final body = m[3]!;
      final words = qrc
          ? _qrcWords(body, start, duration)
          : _durationWords(
              body,
              start,
              relative: krc || _krcWord.hasMatch(body),
            );
      final text = words.isNotEmpty
          ? words.map((w) => w.text).join()
          : body.replaceAll(_durationWord, '').trim();
      if (text.trim().isEmpty) continue;
      final end = duration > 0 ? ms(start + duration) : null;
      lines.add(
        words.isEmpty
            ? LyricLine(ms(start), text, end: end)
            : LyricLine.timed(ms(start), words, end: end),
      );
    }
    lines.sort((a, b) => a.at.compareTo(b.at));
    return ParsedLyrics(
      format: qrc
          ? LyricsFormat.qrc
          : krc
          ? LyricsFormat.krc
          : LyricsFormat.yrc,
      lines: krc ? _krcTranslations(metadata, lines) : lines,
      metadata: metadata,
    );
  }

  static List<LyricWord> _qrcWords(String body, int lineStart, int duration) {
    var cursor = 0;
    final raw = <(int, int, String)>[];
    for (final m in _qrcTime.allMatches(body)) {
      final start = int.parse(m[1]!);
      raw.add((
        start,
        start + int.parse(m[2]!),
        body.substring(cursor, m.start),
      ));
      cursor = m.end;
    }
    if (raw.isEmpty) return const [];
    if (cursor < body.length) {
      final last = raw.removeLast();
      raw.add((last.$1, last.$2, last.$3 + body.substring(cursor)));
    }
    // 词时间都落在 0~行时长内、又不落在绝对行区间内时，按相对行首处理。
    final fitsRelative = raw.every((w) => w.$1 >= 0 && w.$2 <= duration + 50);
    final fitsAbsolute = raw.every(
      (w) => w.$1 >= lineStart - 50 && w.$2 <= lineStart + duration + 50,
    );
    final shift = fitsRelative && !fitsAbsolute ? lineStart : 0;
    return [
      for (final w in raw)
        if (w.$3.isNotEmpty)
          LyricWord(ms(w.$1 + shift), w.$3, end: ms(w.$2 + shift)),
    ];
  }

  static List<LyricWord> _durationWords(
    String body,
    int lineStart, {
    required bool relative,
  }) {
    final tags = _durationWord.allMatches(body).toList();
    final words = <LyricWord>[];
    for (var i = 0; i < tags.length; i++) {
      final t = tags[i];
      final start = int.parse(t[1] ?? t[3]!);
      final duration = int.parse(t[2] ?? t[4]!);
      final at = relative ? lineStart + start : start;
      final prefix = i == 0 ? body.substring(0, t.start) : '';
      final text =
          prefix +
          body.substring(
            t.end,
            i + 1 < tags.length ? tags[i + 1].start : body.length,
          );
      if (text.isEmpty) continue;
      words.add(LyricWord(ms(at), text, end: ms(at + duration)));
    }
    return words;
  }

  /// KRC 把翻译放在 base64 的 `[language:]` 里：
  /// `{"content":[{"type":1,"lyricContent":[["译文"],...]}]}`，type 0 为罗马音。
  static List<LyricLine> _krcTranslations(
    Map<String, String> metadata,
    List<LyricLine> lines,
  ) {
    final raw = metadata['language'];
    if (raw == null || raw.isEmpty) return lines;
    List<String>? translation, romanization;
    try {
      final root = jsonDecode(utf8.decode(base64.decode(raw)));
      for (final track in (root['content'] as List? ?? const [])) {
        final rows = [
          for (final row in (track['lyricContent'] as List? ?? const []))
            (row as List).join(),
        ];
        if (track['type'] == 1) translation ??= rows;
        if (track['type'] == 0) romanization ??= rows;
      }
    } catch (_) {
      // 翻译轨损坏或结构不认识时只丢翻译，正文照常显示。
      return lines;
    }
    final tracks = (translation: translation, romanization: romanization);
    return [
      for (var i = 0; i < lines.length; i++)
        lines[i].copyWith(
          translation: _at(tracks.translation, i),
          romanization: _at(tracks.romanization, i),
        ),
    ];
  }

  static String? _at(List<String>? l, int i) =>
      l == null || i >= l.length || l[i].trim().isEmpty ? null : l[i].trim();
}
