import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show mergeSort;

import 'lyric_line.dart';
import 'lyrics_alignment.dart';
import 'lyrics_edit.dart';

/// A score is the fraction of lead lines with reliable word evidence, not
/// a probability. Short excerpts must not displace a full-length version.
class LyricMatch {
  LyricMatch(this.candidate, this.document, this.times, this.positions);
  final LocalLyricsCandidate? candidate;
  final LyricsAlignment document;
  final List<Object?> times, positions;
  int get trusted => times.length;
  double get coverage => trusted / math.max(1, document.length);
  int get percent => (coverage * 100).round();
  bool get reliable => trusted >= 3 && coverage >= .7;
  double get score => coverage * math.sqrt(trusted);
  bool get suspect => document.length >= 4 && coverage < .35;

  AlignedDocument? aligned({required bool calibrate, required bool fill}) {
    if (!reliable ||
        !(calibrate && document.hasWords || fill && document.incomplete)) {
      return null;
    }
    try {
      return document.merge(
        times,
        positions: positions,
        calibrate: calibrate,
        fillMissing: fill,
      );
    } on FormatException {
      return null;
    }
  }
}

class LyricRanking {
  LyricRanking(this.matches) {
    mergeSort(matches, compare: (a, b) => b.score.compareTo(a.score));
  }
  final List<LyricMatch> matches;
  LyricMatch? get original =>
      matches.where((m) => m.candidate == null).firstOrNull;
  LyricMatch? get best {
    final first = matches.firstOrNull;
    if (first == null || !first.reliable) return null;
    final old = original;
    if (old != null &&
        old != first &&
        old.reliable &&
        first.score < old.score * 1.15) {
      return old;
    }
    if (first.candidate != null && matches.length > 1) {
      final second = matches[1];
      if (second.reliable &&
          first.score < second.score * 1.08 &&
          _signature(first.document) != _signature(second.document)) {
        return null;
      }
    }
    return first;
  }

  static String _signature(LyricsAlignment d) => d.input
      .map((e) => e['text'])
      .join()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '');

  static const files = LocalLibraryFiles();
  static Future<LyricRanking> compare(
    String id,
    String request, {
    List<LyricLine> current = const [],
    LocalLyricsPreview? original,
    List<LocalLyricsCandidate> alternatives = const [],
    bool background = false,
    Duration? duration,
  }) async {
    final documents = <(LocalLyricsCandidate?, LyricsAlignment)>[];
    void add(LocalLyricsCandidate? candidate) {
      final preview = candidate == null ? original : candidate.lyrics.preview;
      if (candidate != null && preview == null) return;
      final source = LyricsAlignment(
        LyricsEdit(
          selected: preview,
          current: current,
          originalTime: (ms) => ms,
        ),
      );
      if (source.length >= 2 && source.length <= 1500) {
        documents.add((candidate, source));
      }
    }

    if (current.isNotEmpty || original != null) add(null);
    for (final item in alternatives) {
      if (documents.length == 6) break;
      if (background &&
          duration != null &&
          duration.inSeconds > 0 &&
          item.durationMs > 0 &&
          (item.durationMs - duration.inMilliseconds).abs() >
              math.max(7000, duration.inMilliseconds ~/ 20)) {
        continue;
      }
      add(item);
    }
    if (documents.isEmpty) return LyricRanking([]);
    final response = await files.compareLyricTimings(id, request, [
      for (final d in documents) d.$2.input,
    ], background: background);
    if (response.length != documents.length) {
      throw const FormatException('alignmentMissing');
    }
    return LyricRanking([
      for (final (index, d) in documents.indexed)
        LyricMatch(
          d.$1,
          d.$2,
          response[index]['lines'] as List<Object?>? ?? const [],
          response[index]['positions'] as List<Object?>? ?? const [],
        ),
    ]);
  }

  static void cancel(String? id) {
    if (id != null) {
      unawaited(files.cancelLyricAlignment(id).catchError((Object _) {}));
    }
  }
}
