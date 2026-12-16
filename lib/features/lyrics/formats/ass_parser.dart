import '../lyric_line.dart';
import 'lyrics_markup.dart';
import 'parsed_lyrics.dart';

/// ASS/SSA 字幕。`{\k}` 卡拉 OK 时长以百分之一秒计，从事件开始累加；`{\kt}` 直接定位。
/// 移植自 ECHOAndroid `EchoAssParser`（AGPL-3.0）。
abstract final class AssParser {
  static final _override = RegExp(r'\{([^}]*)\}');
  static final _karaoke = RegExp(r'\\(kf|ko|kt|k|K)(\d{1,8})');
  static final _drawing = RegExp(r'\\p(\d+)');

  static bool looksLike(String t) {
    final l = t.toLowerCase();
    return l.contains('[events]') && l.contains('dialogue:');
  }

  static String _plain(String t) => decodeEntities(
    t.replaceAll(r'\N', '\n').replaceAll(r'\n', '\n').replaceAll(r'\h', ' '),
  );

  static ParsedLyrics parse(String text) {
    final rows = text.split('\n').map((r) => r.trim()).toList();
    final at = rows.indexWhere((r) => r.toLowerCase() == '[events]');
    final events = at < 0
        ? const <String>[]
        : rows.skip(at + 1).takeWhile((r) => !r.startsWith('[')).toList();
    final format = events
        .where((r) => r.toLowerCase().startsWith('format:'))
        .firstOrNull;
    final fields = format == null
        ? const [
            'layer', 'start', 'end', 'style', 'name', //
            'marginl', 'marginr', 'marginv', 'effect', 'text',
          ]
        : format
              .substring(format.indexOf(':') + 1)
              .split(',')
              .map((f) => f.trim().toLowerCase())
              .toList();
    final si = fields.indexOf('start'), ei = fields.indexOf('end');
    final ti = fields.indexOf('text');
    final lines = <LyricLine>[];
    if (si >= 0 && ei >= 0 && ti == fields.length - 1) {
      for (final e in events) {
        if (!e.toLowerCase().startsWith('dialogue:')) continue;
        final values = _splitLimit(
          e.substring(e.indexOf(':') + 1).trim(),
          fields.length,
        );
        if (values.length != fields.length) continue;
        final start = parseClockMs(values[si]), end = parseClockMs(values[ei]);
        if (end <= start) continue;
        final raw = _withoutDrawings(values[ti]);
        final body = _plain(raw.replaceAll(_override, '')).trim();
        if (body.isEmpty) continue;
        final words = _words(raw, start, end);
        lines.add(
          words.isNotEmpty && words.map((w) => w.text).join().trim() == body
              ? LyricLine.timed(ms(start), _trimEnds(words), end: ms(end))
              : LyricLine(ms(start), body, end: ms(end)),
        );
      }
    }
    lines.sort((a, b) => a.at.compareTo(b.at));
    return ParsedLyrics(format: LyricsFormat.ass, lines: lines);
  }

  static List<String> _splitLimit(String s, int limit) {
    final out = <String>[];
    var rest = s;
    while (out.length < limit - 1) {
      final i = rest.indexOf(',');
      if (i < 0) break;
      out.add(rest.substring(0, i));
      rest = rest.substring(i + 1);
    }
    out.add(rest);
    return out;
  }

  static String _withoutDrawings(String raw) {
    var drawing = false;
    var cursor = 0;
    final b = StringBuffer();
    for (final tag in _override.allMatches(raw)) {
      if (!drawing) b.write(raw.substring(cursor, tag.start));
      final modes = _drawing.allMatches(tag[1]!).toList();
      if (modes.isNotEmpty) drawing = modes.last[1]!.contains(RegExp('[1-9]'));
      b.write(tag[0]);
      cursor = tag.end;
    }
    if (!drawing) b.write(raw.substring(cursor));
    return b.toString();
  }

  static List<LyricWord> _words(String raw, int start, int end) {
    final words = <LyricWord>[];
    var cursor = 0, from = start;
    int? duration;
    var timed = false;
    final content = StringBuffer();
    void flush() {
      final step = duration == null ? 0 : _min(duration!, end - from);
      if (content.isNotEmpty) {
        words.add(
          LyricWord(ms(from), _plain(content.toString()), end: ms(from + step)),
        );
        content.clear();
      }
      from += step;
      duration = null;
    }

    for (final tag in _override.allMatches(raw)) {
      content.write(raw.substring(cursor, tag.start));
      for (final mark in _karaoke.allMatches(tag[1]!)) {
        final time = int.parse(mark[2]!) * 10;
        flush();
        if (mark[1] == 'kt') {
          if (time > end - start) return const [];
          from = start + time;
        } else {
          duration = time;
          timed = true;
        }
      }
      cursor = tag.end;
    }
    content.write(raw.substring(cursor));
    flush();
    return timed ? words : const [];
  }

  static int _min(int a, int b) => a < b ? a : (b < 0 ? 0 : b);

  /// 首尾空白去掉，保证各词拼起来等于整行文字。
  static List<LyricWord> _trimEnds(List<LyricWord> w) {
    final out = [...w.where((x) => x.text.isNotEmpty)];
    if (out.isEmpty) return out;
    final f = out.first, l = out.last;
    out[0] = LyricWord(f.start, f.text.trimLeft(), end: f.end);
    final last = out.length - 1;
    out[last] = LyricWord(l.start, out[last].text.trimRight(), end: l.end);
    return out.where((x) => x.text.isNotEmpty).toList();
  }
}
