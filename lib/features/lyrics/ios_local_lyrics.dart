import 'dart:convert';

import 'formats/lyrics_parser.dart';
import 'lyric_line.dart';
import 'lyric_sidecars.dart';

/// A Files selection keeps its original filename and timeline, including for
/// companions. Only album-wide documents need the CUE interval applied.
class IosLocalLyrics {
  IosLocalLyrics(this._bundle);

  final Map _bundle;

  int get offsetMs => (_bundle['offsetMs'] as int? ?? 0).clamp(-30000, 30000);

  /// Apply the song offset after CUE slicing and companion alignment. Untimed
  /// lyrics retain their negative time and the same offset applies to all words.
  List<LyricLine> adjusted(List<LyricLine> lines) {
    if (offsetMs == 0) return lines;
    final delta = Duration(milliseconds: offsetMs);
    Duration shift(Duration time) {
      final adjusted = time + delta;
      return adjusted.isNegative ? Duration.zero : adjusted;
    }

    return [for (final line in lines) line.retimed(shift)];
  }

  List<LyricLine> _read(Map row) {
    final text = row['text'];
    if (text is! String) return const [];
    try {
      final lines = LyricsParser.parse(
        text,
        fileName: row['name'] as String?,
      ).lines;
      if (!lines.any((l) => l.text.trim().isNotEmpty)) return const [];
      if (row['whole'] != '1') return lines;
      final start = Duration(milliseconds: _bundle['startMs'] as int? ?? 0);
      final end = Duration(milliseconds: _bundle['endMs'] as int? ?? 0);
      final before = Duration(milliseconds: _bundle['beforeMs'] as int? ?? 0);
      Duration move(Duration t) =>
          (t < start
              ? start
              : end > start && t > end
              ? end
              : t) -
          start +
          before;
      if (start == Duration.zero &&
          end == Duration.zero &&
          before == Duration.zero) {
        return lines;
      }
      final sliced = [
        for (final line in lines)
          if (line.at.isNegative)
            line
          else if ((end <= start || line.at < end) &&
              (line.at >= start ||
                  (line.end ?? line.words.lastOrNull?.end ?? line.at) > start))
            line.retimed(move),
      ];
      return sliced.any((l) => l.text.trim().isNotEmpty) ? sliced : const [];
    } on Exception {
      return const [];
    }
  }

  Iterable<Map> _documents(String key) =>
      (_bundle[key] as List? ?? const []).whereType<Map>();

  List<LyricLine> get selected =>
      _read(_documents('selected').firstOrNull ?? const {});

  List<LyricLine> local({required bool sidecarFirst}) {
    final sources = _documents('sources');
    final files = sources.where((r) => r['role'] == 'primary');
    final tags = sources.where((r) => r['role'] == 'embedded');
    var best = const <LyricLine>[];
    String vocals(List<LyricLine> rows) => rows
        .where((r) => !r.background)
        .map((r) => r.text)
        .join()
        .replaceAll(RegExp(r'\s+'), '');
    for (final row in [
      ...(sidecarFirst ? files : tags),
      ...(sidecarFirst ? tags : files),
    ]) {
      final lines = _read(row);
      if (lines.isEmpty) continue;
      if (best.isEmpty ||
          best.first.at.isNegative && !lines.first.at.isNegative) {
        best = lines;
      } else if (!lines.first.at.isNegative &&
          lines.any((l) => l.hasWords) &&
          vocals(lines) == vocals(best)) {
        best = lines;
      }
      if (best.any((l) => !l.background && l.hasWords)) break;
    }
    if (best.isEmpty) return best;
    final translated = <String, List<LyricLine>>{};
    var reading = const <LyricLine>[];
    for (final row in sources) {
      if (row['role'] == 'romanization' && reading.isEmpty) {
        reading = _read(row);
      }
      if (row['role'] != 'translation') continue;
      final lines = _read(row);
      if (lines.isNotEmpty) {
        translated.putIfAbsent(row['language'] as String? ?? '', () => lines);
      }
    }
    final merged = attachLyricSidecars(
      best,
      romanization: reading,
      translation: translated[''] ?? translated.values.firstOrNull ?? const [],
    );
    final alternatives = {
      for (final entry in translated.entries)
        if (entry.key.isNotEmpty)
          entry.key: alignLyricCompanion(best, entry.value, 350),
    };
    return [
      for (final (index, row) in merged.indexed)
        row.copyWith(
          alternates: [
            ...row.alternates,
            for (final entry in alternatives.entries)
              if (entry.value[index] case final text?)
                LyricAlternate('translation', text, language: entry.key),
          ],
        ),
    ];
  }
}

/// Send public lyric fields only. Never forward a file URL, raw plist or metadata.
Map<String, Object?>? iosSharedLyrics(List<LyricLine> rows) {
  if (rows.isEmpty || rows.length > 4000) return null;
  List<Map<String, Object?>> words(List<LyricWord> values) => [
    for (final word in values)
      {
        'text': word.text,
        'startMs': word.start.inMilliseconds,
        'endMs': word.end?.inMilliseconds,
      },
  ];
  Map<String, Object?> encode(LyricLine line) => {
    'text': line.text,
    'timeMs': line.at.isNegative ? null : line.at.inMilliseconds,
    'endMs': ?line.end?.inMilliseconds,
    'agentId': ?line.speaker,
    'translation': ?line.translation,
    'romanization': ?line.romanization,
    'kana': ?line.alternates.where((a) => a.role == 'kana').firstOrNull?.text,
    'words': words(line.words),
    if (line.romanizationWords.isNotEmpty)
      'romanizationWords': words(line.romanizationWords),
    'alternateTexts': [
      for (final alt in line.alternates.where((a) => a.role != 'kana').take(8))
        {'text': alt.text, 'role': alt.role, 'language': ?alt.language},
    ],
  };
  final leads = rows.where((row) => !row.background).toList();
  if (leads.isEmpty) return null;
  final items = leads.map(encode).toList();
  var parent = 0;
  for (final row in rows.where((row) => row.background)) {
    while (parent + 1 < leads.length && leads[parent + 1].at <= row.at) {
      parent++;
    }
    final voices =
        (items[parent]['backgroundVocals'] ??= <Object>[]) as List<Object>;
    if (voices.length < 8) voices.add(encode(row));
  }
  final plain = leads.first.at.isNegative;
  final value = <String, Object?>{
    'kind': plain ? 'plain' : 'synced',
    'offsetMs': 0,
    'lineFormat': 'echo-v1',
    'lines': items,
    if (plain) 'plainText': leads.map((l) => l.text).join('\n'),
  };
  bool fits() => utf8.encode(jsonEncode(value)).length < 512 * 1024 - 16;
  if (!fits()) return null;
  if (!plain) {
    String stamp(Duration time) {
      String pair(int n) => n.toString().padLeft(2, '0');
      return '[${pair(time.inMinutes)}:${pair(time.inSeconds % 60)}.'
          '${(time.inMilliseconds % 1000).toString().padLeft(3, '0')}]';
    }

    value['syncedText'] = [
      for (final line in leads)
        if (!line.at.isNegative)
          stamp(line.at) + line.text.replaceAll(RegExp(r'[\r\n]'), ' '),
    ].join('\n');
    if (!fits()) value.remove('syncedText');
  }
  return value;
}
