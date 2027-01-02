import 'dart:convert';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart' show StringCharacters;

import 'lyric_line.dart';
import 'lyrics_edit.dart';

enum LyricsFormat {
  plain('lrc'),
  enhanced('lrc'),
  ttml('ttml'),
  echo('lyrics.json');

  const LyricsFormat(this.extension);
  final String extension;
}

/// The player already includes the personal timing correction. Only apply
/// unsent display changes from the open sheet, once, to the exported copy.
class LyricsExport {
  LyricsExport(this.source, {this.delta = 0, this.selection});
  final List<LyricLine> source;
  final int delta;
  final LocalLyricsPreview? selection;
  late final lines = delta == 0
      ? source
      : [
          for (final line in source)
            line.retimed(
              (d) =>
                  Duration(milliseconds: math.max(0, d.inMilliseconds + delta)),
            ),
        ];

  static String fileName(String title, LyricsFormat format) {
    final base = title
        .replaceAll(
          RegExp(r'[\x00-\x1f\x7f\\/:*?"<>|\u202a-\u202e\u2066-\u2069]'),
          '_',
        )
        .trim()
        .replaceFirst(RegExp(r'^\.+'), '')
        .characters
        .take(90)
        .join();
    return '${base.isEmpty || base.length > 210 ? "Lyrics" : base}.${format.extension}';
  }

  String encode(LyricsFormat format) => switch (format) {
    LyricsFormat.plain => _lrc(false),
    LyricsFormat.enhanced => _lrc(true),
    LyricsFormat.echo => _json(),
    LyricsFormat.ttml => _ttml(),
  };

  String _json() {
    final edit = LyricsEdit(
      selected: null,
      current: lines,
      originalTime: (ms) => ms,
    );
    final rows = edit.alignmentRows;
    final saved = selection;
    for (final (i, row) in rows.indexed) {
      row['start'] = lines[i].at.isNegative ? -1 : lines[i].at.inMilliseconds;
      final original = saved?.lines.elementAtOrNull(i);
      if (original != null && original.text == row['text']) {
        row['kana'] = original.kana;
        row['speakerId'] = original.speakerId;
      }
    }
    return jsonEncode({
      'version': 1,
      'format': 'Json',
      'metadata': saved?.metadata ?? const <String, String>{},
      'offset': 0,
      'lines': rows,
    });
  }

  String _lrc(bool enhanced) {
    String stamp(Duration d) => lyricTimestamp(d.inMilliseconds);
    String angle(Duration d) =>
        stamp(d).replaceAll('[', '<').replaceAll(']', '>');
    String flat(String text) => text.replaceAll(RegExp(r'[\r\n]+'), ' ');
    final out = StringBuffer();
    for (final line in lines) {
      final prefix = line.at.isNegative ? '' : stamp(line.at);
      out.write(prefix);
      final words = LyricWord.alignToText(line.text, line.words);
      if (!enhanced || words.isEmpty || line.at.isNegative) {
        out.write(flat(line.text));
      } else {
        for (final (i, word) in words.indexed) {
          out.write('${angle(word.start)}${flat(word.text)}');
          final stop = word.end ?? (i == words.length - 1 ? line.end : null);
          final next = words.elementAtOrNull(i + 1)?.start;
          if (stop != null &&
              stop >= word.start &&
              (next == null || stop < next)) {
            out.write(angle(stop));
          }
        }
      }
      out.writeln();
      if (line.translation?.trim().isNotEmpty == true) {
        out.writeln('$prefix${flat(line.translation!)}');
      }
    }
    return out.toString().trimRight();
  }

  String _ttml() {
    String escape(String text) => const HtmlEscape().convert(
      text.replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), ''),
    );
    String clock(Duration d) {
      final h = d.inHours.toString().padLeft(2, '0');
      final short = lyricTimestamp(d.inMilliseconds % 3600000);
      return '$h:${short.substring(1, short.length - 1)}';
    }

    String time(Duration begin, Duration? end) => begin.isNegative
        ? ''
        : ' begin="${clock(begin)}"${end == null || end < begin ? '' : ' end="${clock(end)}"'}';
    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xml:lang="und" xml:space="preserve"><body><div>\n',
    );
    for (final line in lines) {
      final timing = time(line.at, line.end ?? line.words.lastOrNull?.end);
      out.write('<p$timing>');
      if (line.background) out.write('<span ttm:role="x-bg"$timing>');
      final words = LyricWord.alignToText(line.text, line.words);
      if (words.isEmpty) out.write(escape(line.text));
      for (final word in words) {
        out.write(
          '<span${time(word.start, word.end)}>${escape(word.text)}</span>',
        );
      }
      final seen = <String>{};
      void companion(String role, String? text, [String? lang]) {
        if (text == null || text.isEmpty || !seen.add('$role:$text')) return;
        out.write(
          '<span ttm:role="$role"${lang == null ? '' : ' xml:lang="${escape(lang)}"'}>${escape(text)}</span>',
        );
      }

      companion('x-translation', line.translation);
      companion('x-roman', line.romanization);
      for (final a in line.alternates) {
        if (a.role == 'translation' || a.role == 'romanization') {
          companion(
            a.role == 'translation' ? 'x-translation' : 'x-roman',
            a.text,
            a.language,
          );
        }
      }
      if (line.background) out.write('</span>');
      out.writeln('</p>');
    }
    out.write('</div></body></tt>');
    return out.toString();
  }
}
