import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show mergeSort;
import 'package:material_ui/material_ui.dart' show StringCharacters;

import 'lyric_line.dart';
import 'lyric_calibration.dart';

typedef _Row = Map<String, Object?>;
typedef _Edit = ({int start, String text});

String lyricTimestamp(int ms) {
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  final fraction = (ms % 1000).toString().padLeft(3, '0');
  return '[$minutes:$seconds.$fraction]';
}

/// 编辑器只展示主唱行，提交时把改动合回 EchoLyricsJson v1 的完整时间轴。
class LyricsEdit {
  LyricsEdit({
    required LocalLyricsPreview? selected,
    required List<LyricLine> current,
    required int Function(int) originalTime,
    this.calibration,
  }) : _format = selected?.format ?? 'json',
       _metadata = selected?.metadata ?? const {},
       _offset = selected?.offsetMs ?? 0,
       _rows = selected == null
           ? [for (final line in current) _displayRow(line, originalTime)]
           : [for (final line in selected.lines) _savedRow(line)];

  final String _format;
  final Map<String, String> _metadata;
  final int _offset;
  final List<_Row> _rows;
  final LyricCalibration? calibration;
  late final _leads = _rows.where((r) => r['background'] != true).toList();

  // Work on copies so cancelling an alignment leaves the editor untouched.
  List<Map<String, Object?>> get alignmentRows => [
    for (final row in _rows) {...row},
  ];

  String encodeRows(List<Map<String, Object?>> rows) => jsonEncode({
    'version': 1,
    'format': _format.isEmpty
        ? 'Json'
        : _format[0].toUpperCase() + _format.substring(1),
    'metadata': _metadata,
    'offset': _offset,
    'lines': rows,
  });

  late final String initial = _leads
      .map((row) {
        final start = row['start'] as int;
        final stamp = start < 0 ? '' : lyricTimestamp(start);
        return stamp + (row['text'] as String);
      })
      .join('\n');

  static _Row _savedRow(LocalLyricsLine line) => {
    'start': line.startMs ?? -1,
    'end': line.endMs,
    'text': line.text,
    'translation': line.translation,
    'romanization': line.romanization,
    'romanizationWords': <_Row>[
      for (final w in line.romanizationWords)
        {'start': w.startMs, 'end': w.endMs, 'text': w.text},
    ],
    'kana': line.kana,
    'speaker': line.speaker,
    'speakerId': line.speakerId,
    'background': line.background,
    'alternates': [
      for (final a in line.alternateTexts)
        {'role': a.role, 'language': a.language, 'text': a.text},
    ],
    'words': <_Row>[
      for (final w in line.words)
        {'start': w.startMs, 'end': w.endMs, 'text': w.text},
    ],
  };

  static _Row _displayRow(LyricLine line, int Function(int) originalTime) {
    int time(Duration d) =>
        d.isNegative ? -1 : math.max(0, originalTime(d.inMilliseconds));
    return {
      'start': line.sourceAt?.inMilliseconds ?? time(line.at),
      'end': line.end == null ? null : time(line.end!),
      'text': line.text,
      'translation': line.translation,
      'romanization': line.romanization,
      'romanizationWords': <_Row>[
        for (final w in line.romanizationWords)
          {
            'start': time(w.start),
            'end': w.end == null ? null : time(w.end!),
            'text': w.text,
          },
      ],
      'speaker': line.speaker,
      'background': line.background,
      'alternates': [
        for (final a in line.alternates)
          {'role': a.role, 'language': a.language, 'text': a.text},
      ],
      'words': <_Row>[
        for (final w in line.words)
          {
            'start': time(w.start),
            'end': w.end == null ? null : time(w.end!),
            'text': w.text,
          },
      ],
    };
  }

  static final _stamp = RegExp(r'^\[(\d{1,6}):([0-5]?\d)(?:[.:](\d{1,3}))?\]');

  static _Edit _parse(String line) {
    final stamp = _stamp.firstMatch(line);
    if (stamp == null) return (start: -1, text: line);
    final ms =
        int.parse(stamp[1]!) * 60000 +
        int.parse(stamp[2]!) * 1000 +
        int.parse((stamp[3] ?? '').padRight(3, '0'));
    return (start: ms, text: line.substring(stamp.end));
  }

  /// 先认完全相同的行，再按时间和原文匹配改字和重新打轴的行。同一行只用一次。
  ({String text, bool warn}) apply(String text) {
    final edits = const LineSplitter()
        .convert(text)
        .where((s) => s.trim().isNotEmpty)
        .map(_parse)
        .toList();
    if (edits.isEmpty || edits.every((e) => e.text.trim().isEmpty)) {
      throw const FormatException('empty');
    }
    final timed = edits.any((e) => e.start >= 0);
    // 已有的混合时间轴允许原位改字，不能让一次普通改字被未打轴的原行拦住。
    final sameTimeline =
        edits.length == _leads.length &&
        edits.indexed.every((e) => e.$2.start == _leads[e.$1]['start']);
    if (!sameTimeline && timed && edits.any((e) => e.start < 0)) {
      throw const FormatException('mixed');
    }
    final matches = List<int?>.filled(edits.length, null);
    final used = <int>{};
    final original = [
      for (final r in _leads)
        (start: r['start'] as int, text: r['text'] as String),
    ];
    void match(Object? Function(_Edit) key) {
      final lookup = <Object, Queue<int>>{};
      for (final (i, old) in original.indexed) {
        final id = key(old);
        if (id != null && !used.contains(i)) (lookup[id] ??= Queue()).add(i);
      }
      for (final (i, edit) in edits.indexed) {
        if (matches[i] != null) continue;
        final rows = lookup[key(edit)];
        if (rows != null && rows.isNotEmpty) {
          final row = rows.removeFirst();
          used.add(row);
          matches[i] = row;
        }
      }
    }

    if (sameTimeline) {
      for (var i = 0; i < edits.length; i++) {
        used.add(i);
        matches[i] = i;
      }
    } else {
      match((e) => e);
      match((e) => e.start < 0 ? null : e.start);
      match((e) => e.text.isEmpty ? null : e.text);
    }
    if (original.length == edits.length) {
      for (var i = 0; i < edits.length; i++) {
        if (matches[i] == null && !used.contains(i)) {
          used.add(i);
          matches[i] = i;
        }
      }
    }
    var warn =
        used.length != original.length ||
        (!timed && original.any((row) => row.start >= 0));
    final changed = <_Row>[];
    for (final (i, edit) in edits.indexed) {
      final source = matches[i];
      if (source == null) {
        changed.add({
          'start': edit.start,
          'text': edit.text,
          'words': const [],
        });
        continue;
      }
      final row = _leads[source];
      final old = original[source];
      final shift = timed && old.start >= 0 ? edit.start - old.start : 0;
      final end = row['end'] as int?;
      final words = row['words'] as List<_Row>;
      final parts = _retitle(words, old.text, edit.text);
      if (words.isNotEmpty && (parts == null || !timed)) warn = true;
      changed.add({
        ...row,
        'text': edit.text,
        'start': edit.start,
        'end': end == null || !timed ? null : math.max(edit.start, end + shift),
        'romanizationWords': [
          if (timed)
            for (final word in row['romanizationWords'] as List<_Row>)
              {
                'text': word['text'],
                'start': math.max(0, (word['start'] as int) + shift),
                if (word['end'] case final int value)
                  'end': math.max(0, value + shift),
              },
        ],
        'words': [
          if (parts != null && timed)
            for (final (j, word) in words.indexed)
              {
                'text': parts[j],
                'start': math.max(0, (word['start'] as int) + shift),
                if (word['end'] case final int finish)
                  'end': math.max(0, finish + shift),
              },
        ],
      });
    }
    final background = _rows.where((r) => r['background'] == true);
    if (sameTimeline) {
      // 同时出现的主唱与和声也保留其原始相对次序。
      final leads = List<_Row>.of(changed);
      var index = 0;
      changed.clear();
      for (final row in _rows) {
        changed.add(row['background'] == true ? row : leads[index++]);
      }
    } else if (timed) {
      changed.addAll(background);
      mergeSort(
        changed,
        compare: (a, b) => (a['start'] as int).compareTo(b['start'] as int),
      );
    } else if (background.isNotEmpty) {
      warn = true;
    }
    if (calibration case final c?) {
      for (final anchor in [c.lyricStart, c.lyricEnd]) {
        if (!changed.any(
          (r) =>
              r['background'] != true &&
              ((r['start'] as int) - anchor).abs() <= 1,
        )) {
          warn = true;
        }
      }
    }
    return (text: encodeRows(changed), warn: warn);
  }

  // 按字素切分，不把组合字或 emoji 拆开。长度变化限于一个词时仍可保留全部时间。
  static List<String>? _retitle(List<_Row> words, String old, String next) {
    final parts = [for (final word in words) word['text'] as String];
    if (old == next || parts.isEmpty) return parts;
    if (parts.join() != old) return null;
    final before = old.characters.toList();
    final after = next.characters.toList();
    final delta = after.length - before.length;
    var left = 0, right = 0;
    while (left < math.min(before.length, after.length) &&
        before[left] == after[left]) {
      left++;
    }
    while (right + left < math.min(before.length, after.length) &&
        before[before.length - right - 1] == after[after.length - right - 1]) {
      right++;
    }
    var cursor = 0;
    var adjusted = false;
    final result = <String>[];
    for (final part in parts) {
      var length = part.characters.length;
      if (!adjusted &&
          delta != 0 &&
          left >= cursor &&
          before.length - right <= cursor + length) {
        length += delta;
        adjusted = true;
      }
      if (length <= 0 || cursor + length > after.length) return null;
      result.add(after.sublist(cursor, cursor + length).join());
      cursor += length;
    }
    return cursor == after.length ? result : null;
  }
}
