import 'dart:math' as math;
import 'package:flutter/foundation.dart' show mergeSort;

import 'lyrics_edit.dart';

typedef _Row = Map<String, Object?>;

class AlignedDocument {
  const AlignedDocument(this.json, this.count, this.preview, {this.shift});
  final String json;
  final int count;
  final List<String> preview;

  /// Non-null when the original word boundaries have only moved together.
  final int? shift;
}

/// Only lead vocals go to the model. Its unit offsets and Dart substring
/// boundaries both count UTF-16 code units.
class LyricsAlignment {
  LyricsAlignment(this.draft) : rows = draft.alignmentRows;
  final LyricsEdit draft;
  final List<Map<String, Object?>> rows;
  late final _leads = rows
      .where(
        (row) =>
            row['background'] != true &&
            (row['text'] as String).trim().isNotEmpty,
      )
      .toList();

  List<Map<String, Object>> get input => [
    for (final row in _leads)
      {'text': row['text'] as String, 'start': row['start'] as int},
  ];
  bool get hasWords => _leads.any((row) => (row['words'] as List).isNotEmpty);
  bool get incomplete => _leads.any((row) => (row['words'] as List).isEmpty);
  int get length => _leads.length;

  /// A stable offset preserves authored note lengths, spaces, and readings.
  /// When time drifts, only well-supported lines can replace existing words.
  AlignedDocument merge(
    List<Object?> result, {
    bool calibrate = false,
    bool fillMissing = true,
    List<Object?> positions = const [],
  }) {
    final trusted = <int, List<_Row>>{};
    for (final item in result) {
      if (item case {
        'index': final int index,
      } when index >= 0 && index < length) {
        final words = _readWords(_leads[index]['text'] as String, item);
        if (words != null) trusted[index] = words;
      }
    }
    if (trusted.isEmpty) throw const FormatException('alignmentMismatch');
    final deltas = <int, int>{};
    for (final entry in trusted.entries) {
      final row = _leads[entry.key];
      if ((row['words'] as List).isEmpty) continue;
      final shift = _lineShift(row, entry.value);
      if (shift != null) deltas[entry.key] = shift;
    }
    final stable = calibrate ? _consistentShift(deltas) : null;
    final canReplace =
        calibrate &&
        stable == null &&
        trusted.length * 2 >= length &&
        deltas.length >= math.min(3, length) &&
        deltas.values.where((d) => d.abs() >= 120).length >= 2;
    if (stable != null && stable.abs() >= 80) {
      for (final row in rows) {
        if ((row['start'] as int) >= 0) _move(row, stable);
      }
    }
    final shifted = stable != null && stable.abs() >= 80;
    final changed = <int>{};
    if (shifted) changed.addAll(deltas.keys);
    for (final entry in trusted.entries) {
      final row = _leads[entry.key];
      final hadWords = (row['words'] as List).isNotEmpty;
      if (hadWords ? !canReplace : !fillMissing) continue;
      final start = entry.value.first['start'] as int;
      final old = row['start'] as int;
      if (old >= 0) _move(row, start - old);
      row['start'] = start;
      row['end'] = entry.value.last['end'];
      row['words'] = entry.value;
      changed.add(entry.key);
    }
    if (changed.isEmpty) {
      throw FormatException(
        calibrate &&
                deltas.isNotEmpty &&
                deltas.values.every((d) => d.abs() < 120)
            ? 'alignmentAccurate'
            : 'alignmentMismatch',
      );
    }
    // For text-only lyrics the model can still locate a line even if it
    // cannot reliably split the words. Never invent individual word times.
    for (final pair in positions) {
      if (pair case [final int i, final int start]
          when i >= 0 &&
              i < length &&
              start >= 0 &&
              start <= 900000 &&
              (_leads[i]['start'] as int) < 0) {
        _leads[i]['start'] = start;
      }
    }
    _fillUntimed();
    final preview = [
      for (final i in (changed.toList()..sort()).take(5))
        '${lyricTimestamp(_leads[i]['start'] as int)}  ${_leads[i]['text']}',
    ];
    mergeSort(
      rows,
      compare: (a, b) => (a['start'] as int).compareTo(b['start'] as int),
    );
    return AlignedDocument(
      draft.encodeRows(rows),
      changed.length,
      preview,
      shift: shifted ? stable : null,
    );
  }

  void _fillUntimed() {
    var previous = -1;
    for (var i = 0; i <= length; i++) {
      if (i < length && (_leads[i]['start'] as int) < 0) continue;
      if (previous + 1 < i) {
        final left = previous < 0 ? 0 : _leads[previous]['start'] as int;
        final right = i == length
            ? (_leads[previous]['end'] as int? ?? left)
            : _leads[i]['start'] as int;
        for (var j = previous + 1; j < i; j++) {
          _leads[j]['start'] =
              left + (right - left) * (j - previous) ~/ (i - previous);
        }
      }
      previous = i;
    }
  }

  static void _move(_Row row, int delta) {
    void move(_Row part) {
      for (final key in ['start', 'end']) {
        if (part[key] case final int ms) part[key] = math.max(0, ms + delta);
      }
    }

    move(row);
    for (final key in ['words', 'romanizationWords']) {
      row[key] = (row[key] as List).cast<_Row>().map((original) {
        final copy = {...original};
        move(copy);
        return copy;
      }).toList();
    }
  }

  static int _median(List<int> values) {
    values.sort();
    return (values[(values.length - 1) ~/ 2] + values[values.length ~/ 2]) ~/ 2;
  }

  static int? _lineShift(_Row row, List<_Row> predicted) {
    final starts = <int, int>{};
    var index = 0;
    for (final word in (row['words'] as List).cast<_Row>()) {
      starts[index] = word['start'] as int;
      index += (word['text'] as String).length;
    }
    index = 0;
    final diffs = <int>[];
    for (final word in predicted) {
      final old = starts[index];
      if (old != null) diffs.add((word['start'] as int) - old);
      index += (word['text'] as String).length;
    }
    return diffs.isEmpty ? null : _median(diffs);
  }

  int? _consistentShift(Map<int, int> deltas) {
    if (deltas.length < 3 || deltas.length * 2 < length) return null;
    final ordered = deltas.keys.toList()..sort();
    if (ordered.last - ordered.first < (length - 1) / 2) return null;
    final centre = _median(deltas.values.toList());
    final agreeing = ordered
        .where((i) => (deltas[i]! - centre).abs() <= 180)
        .length;
    if (agreeing * 5 < deltas.length * 4) return null;
    final n = math.max(1, ordered.length ~/ 3);
    int medianOf(Iterable<int> group) =>
        _median([for (final i in group) deltas[i]!]);
    if ((medianOf(ordered.take(n)) - medianOf(ordered.reversed.take(n))).abs() >
        180) {
      return null;
    }
    return centre;
  }

  static List<_Row>? _readWords(String text, Map<Object?, Object?> item) {
    if (item
        case {
          'ends': final List<int> ends,
          'startsMs': final List<int> starts,
          'endsMs': final List<int> stops,
        }
        when ends.isNotEmpty &&
            ends.length == starts.length &&
            starts.length == stops.length &&
            ends.last == text.length) {
      var from = 0;
      final words = <_Row>[];
      for (var i = 0; i < ends.length; i++) {
        final end = ends[i];
        if (end <= from ||
            end > text.length ||
            starts[i] < 0 ||
            stops[i] < starts[i] ||
            stops[i] > 900000 ||
            (i > 0 && starts[i] < starts[i - 1]) ||
            (end < text.length && (text.codeUnitAt(end) & 0xfc00) == 0xdc00)) {
          return null;
        }
        words.add({
          'text': text.substring(from, end),
          'start': starts[i],
          'end': stops[i],
        });
        from = end;
      }
      return words;
    }
    return null;
  }
}
