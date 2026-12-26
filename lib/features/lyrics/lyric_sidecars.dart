import 'dart:collection';

import 'lyric_line.dart';

/// Attach each timed companion once. Untimed companions follow the lead rows.
List<LyricLine> attachLyricSidecars(
  List<LyricLine> lines, {
  List<LyricLine> translation = const [],
  List<LyricLine> romanization = const [],
  int toleranceMs = 350,
}) {
  if (translation.isEmpty && romanization.isEmpty) return lines;
  final translated = alignLyricCompanion(lines, translation, toleranceMs);
  final romanized = _alignRows(lines, romanization, toleranceMs);
  return [
    for (final (index, line) in lines.indexed)
      if (translated[index] != null || romanized[index] != null)
        line.copyWith(
          translation: line.translation ?? translated[index],
          romanization: line.romanization ?? romanized[index]?.text,
          romanizationWords:
              line.romanizationWords.isEmpty &&
                  (line.romanization == null ||
                      line.romanization == romanized[index]?.text)
              ? romanized[index]?.words
              : null,
        )
      else
        line,
  ];
}

/// Match exact times first, so a nearby row cannot take a later row's match.
List<String?> alignLyricCompanion(
  List<LyricLine> lines,
  List<LyricLine> companion,
  int toleranceMs,
) {
  return [
    for (final row in _alignRows(lines, companion, toleranceMs)) row?.text,
  ];
}

List<LyricLine?> _alignRows(
  List<LyricLine> lines,
  List<LyricLine> companion,
  int toleranceMs,
) {
  final matches = List<LyricLine?>.filled(lines.length, null);
  if (companion.isEmpty) return matches;
  final lead = [
    for (final (index, line) in lines.indexed)
      if (!line.background && line.text.trim().isNotEmpty) index,
  ];
  final timed = SplayTreeMap<int, Queue<LyricLine>>();
  for (final row in companion) {
    if (!row.at.isNegative && row.text.trim().isNotEmpty) {
      (timed[row.at.inMilliseconds] ??= Queue()).add(row);
    }
  }
  if (timed.isEmpty) {
    // 纯文本伴随文件经常从第一句人声开始，缺少前奏的作词、作曲署名。
    final vocals = lead
        .skipWhile((i) => _credit.hasMatch(lines[i].text))
        .toList();
    final target = vocals.length == companion.length ? vocals : lead;
    for (final (index, lineIndex) in target.indexed) {
      final text = companion.elementAtOrNull(index)?.text;
      if (text?.trim().isNotEmpty == true) {
        matches[lineIndex] = companion[index];
      }
    }
    return matches;
  }

  LyricLine? take(int at) {
    final queue = timed[at];
    if (queue == null) return null;
    final text = queue.removeFirst();
    if (queue.isEmpty) timed.remove(at);
    return text;
  }

  // 时间相同的先配，其余按时间差从小到大配，每句只用一次：逐行取最近会让
  // 紧挨在歌词前的署名行抢走下一句的翻译。
  final timedLead = lead.where((index) => !lines[index].at.isNegative);
  for (final index in timedLead) {
    matches[index] = take(lines[index].at.inMilliseconds);
  }
  if (timed.isEmpty || toleranceMs <= 0) return matches;
  // 配对前不修改时间表。每行在有序时间里二分到容差左端，兼容乱序原文。
  final times = timed.keys.toList(growable: false);
  final pairs = <(int, int, int)>[];
  for (final index in timedLead) {
    if (matches[index] != null) continue;
    if (_credit.hasMatch(lines[index].text)) continue;
    final at = lines[index].at.inMilliseconds;
    var low = 0, high = times.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (times[mid] < at - toleranceMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < times.length && times[i] <= at + toleranceMs; i++) {
      pairs.add(((times[i] - at).abs(), index, times[i]));
    }
  }
  pairs.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  for (final (_, index, time) in pairs) {
    if (matches[index] == null && timed.containsKey(time)) {
      matches[index] = take(time);
    }
  }
  return matches;
}

final _credit = RegExp(
  r'^\s*(作词|作詞|作曲|编曲|編曲|词|詞|曲|制作人|製作人|监制|混音|母带|和声|'
  r'lyrics?|lyricist|composer|arranger|producer|music|written by)\s*[:：]',
  caseSensitive: false,
);

/// 署名行（「曲：竹内まりや」「作词 : …」）带着与相邻歌词相同的翻译或注音时，
/// 那是按时间就近配错的，去掉署名行上的这一份。已缓存的网络歌词也照此修正。
List<LyricLine> dropBorrowedCompanions(List<LyricLine> lines) {
  List<LyricLine>? out;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!_credit.hasMatch(line.text)) continue;
    bool shared(String? Function(LyricLine) of) {
      final value = of(line);
      if (value == null || value.trim().isEmpty) return false;
      for (final j in [i - 1, i + 1]) {
        if (j < 0 || j >= lines.length) continue;
        if (lines[j].text != line.text && of(lines[j]) == value) return true;
      }
      return false;
    }

    final translation = shared((l) => l.translation);
    final romanization = shared((l) => l.romanization);
    if (!translation && !romanization) continue;
    (out ??= [...lines])[i] = line.withoutCompanions(
      translation: translation,
      romanization: romanization,
    );
  }
  return out ?? lines;
}
