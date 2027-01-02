import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show StringCharacters;

import '../library/track.dart';
import 'lyric_line.dart';
import 'lyric_calibration.dart';
import 'lyric_sidecars.dart';

/// 本机曲目的内嵌歌词、同名歌词文件和网络歌词。
///
/// 查找、解码和各格式解析都在原生层（沿用 ECHOAndroid 的 `EchoLyricsParser`），
/// 这里按「歌词优先」挑一份，转成带逐字时间的 [LyricLine]。
/// 读不到可用的歌词时返回空列表。最近几首的结果留在内存，
/// 反复打开播放页不重复读文件。
class DeviceLyrics {
  DeviceLyrics(
    this._library, {
    required this.priority,
    this.onlineEnabled,
    this.readOnline,
    this.readCachedOnline,
    this.readSelection,
    this.readPersonalOffset,
    this.readCalibration,
  });

  final bool Function()? onlineEnabled;
  final Future<LocalLyricsPreview?> Function(String)? readOnline;
  final Future<LocalLyricsPreview?> Function(String)? readCachedOnline;
  final Future<LocalLyricsDocument?> Function(String)? readSelection;
  final Future<int> Function(String)? readPersonalOffset;
  final Future<Map<String, Object?>?> Function(String)? readCalibration;

  final LocalMusicLibrary _library;

  /// 当前的「设置 → 歌词 → 歌词优先」，读取时才取值。
  final String Function() priority;

  static const _keep = 8;
  final _cache =
      <
        (String, String, bool, String, String, String, Duration),
        Future<List<LyricLine>>
      >{};

  Future<List<LyricLine>> load(Track track) async {
    final readOffset = readPersonalOffset;
    final lines = await _unshifted(track);
    if (lines.isEmpty) return lines;
    final offset = readOffset == null
        ? 0
        : await _quiet(() => readOffset(track.id)) ?? 0;
    final read = readCalibration;
    final saved = read == null
        ? null
        : LyricCalibration.fromMap(await _quiet(() => read(track.id)));
    final calibration = saved != null && saved.matches(lines) ? saved : null;
    if (offset == 0 && calibration == null) return lines;
    Duration shift(Duration time) {
      final milliseconds = time.inMilliseconds;
      final value = Duration(
        milliseconds:
            (calibration?.correct(milliseconds) ?? milliseconds) + offset,
      );
      return value.isNegative ? Duration.zero : value;
    }

    return [for (final line in lines) line.retimed(shift)];
  }

  void invalidateAll() => _cache.clear();

  Future<List<LyricLine>> _unshifted(Track track) {
    final pref = priority();
    final useOnline = onlineEnabled?.call() == true && readOnline != null;
    final key = (
      track.id,
      pref,
      useOnline,
      track.title,
      track.artist,
      track.album,
      track.duration,
    );
    final hit = _cache.remove(key);
    if (hit != null) return _cache[key] = hit;
    var retryOnline = false;
    late final Future<List<LyricLine>> loading;
    loading = _load(track.id, pref, useOnline, () => retryOnline = true).then(
      (lines) {
        if ((retryOnline || lines.isEmpty) && identical(_cache[key], loading)) {
          _cache.remove(key);
        }
        return lines;
      },
      onError: (Object error, StackTrace stack) {
        if (identical(_cache[key], loading)) _cache.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _cache[key] = loading;
    if (_cache.length > _keep) _cache.remove(_cache.keys.first);
    return loading;
  }

  void invalidate(String trackId) =>
      _cache.removeWhere((key, _) => key.$1 == trackId);

  Future<List<LyricLine>> _load(
    String trackId,
    String pref,
    bool useOnline,
    void Function() retryOnline,
  ) async {
    final read = readSelection;
    if (read != null) {
      final selected = displayLines(
        (await _quiet(() => read(trackId)))?.preview,
      );
      if (selected.isNotEmpty) return selected;
    }

    final onlineReader = useOnline ? readOnline : readCachedOnline;
    Future<List<LyricLine>> online() async {
      if (onlineReader == null) return const [];
      final lines = displayLines(await _quiet(() => onlineReader(trackId)));
      if (useOnline && lines.isEmpty) retryOnline();
      return lines;
    }

    final onlineFirst = onlineReader != null && pref == '网络歌词';
    final firstOnline = onlineFirst ? await online() : const <LyricLine>[];
    if (firstOnline.isNotEmpty) return firstOnline;
    final sources = await _library.readTrackLyrics(trackId);
    final fileFirst = pref == '同名 .lrc 文件';
    final files = sources.files.where(
      (f) => f.role == LocalLyricsFileRole.primary,
    );
    final candidates = <LocalLyricsFile?>[
      if (!fileFirst) null,
      ...files,
      if (fileFirst) null,
    ];
    List<LyricLine>? plain;
    LocalLyricsFile? plainFile;
    List<LyricLine>? embeddedTimed;
    (String, List<LyricLine>, LocalLyricsFile)? lineTimedFile;
    for (final file in candidates) {
      if (lineTimedFile case (final stem, _, _)) {
        if (file == null) break;
        if (_fileStem(file.path) != stem) continue;
      }
      final preview = file == null
          ? sources.embedded?.preview
          : await _readFile(trackId, file.path);
      final parsed = displayLines(preview);
      final lines = file == null ? _restoreEmbeddedWordTimes(parsed) : parsed;
      if (lines.isEmpty) continue;
      if (!lines.first.at.isNegative) {
        if (lines.any((line) => !line.background && line.hasWords)) {
          if (embeddedTimed == null || _sameLyrics(embeddedTimed, lines)) {
            return _withSidecars(trackId, sources, lines, file);
          }
        } else if (file == null) {
          embeddedTimed = lines;
        } else if (embeddedTimed == null) {
          lineTimedFile ??= (_fileStem(file.path), lines, file);
        }
        continue;
      }
      if (plain == null) {
        plain = lines;
        plainFile = file;
      }
    }
    if (embeddedTimed != null) {
      return _withSidecars(trackId, sources, embeddedTimed, null);
    }
    if (lineTimedFile case (_, final lines, final file)) {
      return _withSidecars(trackId, sources, lines, file);
    }
    final fallback = onlineFirst ? const <LyricLine>[] : await online();
    if (fallback.isNotEmpty || plain == null) return fallback;
    return _withSidecars(trackId, sources, plain, plainFile);
  }

  static bool _sameLyrics(List<LyricLine> left, List<LyricLine> right) {
    String words(List<LyricLine> lines) => lines
        .where((l) => !l.background)
        .map((l) => l.text)
        .join()
        .replaceAll(RegExp(r'\s+'), '');
    return words(left) == words(right);
  }

  static String _fileStem(String path) {
    final name = path.split('/').last.toLowerCase();
    final portableSuffix = const [
      '.echo-lyrics.json',
      '.lyrics.json',
      '.lyrics.xml',
      '.lyricsfile.yaml',
      '.lyricsfile.yml',
    ].where(name.endsWith).firstOrNull;
    final dot = portableSuffix != null
        ? name.length - portableSuffix.length
        : name.lastIndexOf('.');
    return (dot < 0 ? name : name.substring(0, dot)).replaceAll(
      RegExp(r'[\s._-]+'),
      '',
    );
  }

  static List<LyricLine> displayLines(LocalLyricsPreview? preview) {
    if (preview == null) return const [];
    final timed = toLines(preview);
    if (timed.any((line) => line.text.trim().isNotEmpty)) {
      return dropBorrowedCompanions(timed);
    }
    return [
      for (final line in preview.lines)
        if (line.startMs == null &&
            !line.background &&
            line.text.trim().isNotEmpty)
          LyricLine(
            LyricLine.untimed,
            line.text,
            translation: line.translation,
            romanization: line.romanization,
            alternates: _alternates(line),
          ),
    ];
  }

  /// Some embedded synchronised tags repeat the entire line at each character timestamp.
  /// Require the pattern in distinct lines before reinterpreting any repetitions.
  static List<LyricLine> _restoreEmbeddedWordTimes(List<LyricLine> lines) {
    final repaired = <LyricLine>[];
    final matched = <String>{};
    for (var start = 0; start < lines.length;) {
      final first = lines[start];
      var end = start + 1;
      while (end < lines.length &&
          lines[end].text == first.text &&
          lines[end].speaker == first.speaker &&
          lines[end].background == first.background) {
        end++;
      }
      final group = lines.getRange(start, end);
      final text = first.text.characters.toList();
      if (end - start >= 4 &&
          text.length == end - start &&
          !first.at.isNegative &&
          !first.background &&
          group.every(
            (line) =>
                !line.hasWords &&
                line.translation == first.translation &&
                line.romanization == first.romanization &&
                line.alternates.isEmpty,
          ) &&
          List.generate(end - start - 1, (i) {
            final gap = lines[start + i + 1].at - lines[start + i].at;
            return gap > Duration.zero &&
                gap <= const Duration(milliseconds: 900);
          }).every((valid) => valid)) {
        matched.add(first.text);
        repaired.add(
          LyricLine.timed(
            first.at,
            [
              for (var i = start; i < end; i++)
                LyricWord(
                  lines[i].at,
                  text[i - start],
                  end: i + 1 < end ? lines[i + 1].at : lines[i].end,
                ),
            ],
            end: lines[end - 1].end,
            sourceAt: first.sourceAt,
            speaker: first.speaker,
            translation: first.translation,
            untaggedLrcPair: first.untaggedLrcPair,
            romanization: first.romanization,
          ),
        );
      } else {
        repaired.addAll(group);
      }
      start = end;
    }
    return matched.length >= 2 ? repaired : lines;
  }

  /// 同名翻译、罗马音文件按行开始时间补到主歌词里，主歌词自带的优先。
  Future<List<LyricLine>> _withSidecars(
    String trackId,
    LocalTrackLyrics sources,
    List<LyricLine> lines,
    LocalLyricsFile? primary,
  ) async {
    final files = <String, List<LyricLine>>{};
    Future<List<LyricLine>> loadFile(String path) async =>
        files[path] ??= displayLines(await _readFile(trackId, path));
    Future<List<LyricLine>> read(
      LocalLyricsFileRole role,
      String? associated,
    ) async {
      final paths = primary?.hasCompanions == true
          ? [?associated]
          : sources.files.where((f) => f.role == role).map((f) => f.path);
      for (final path in paths) {
        final values = await loadFile(path);
        if (values.isNotEmpty) return values;
      }
      return const [];
    }

    final original =
        primary ??
        sources.files
            .where((e) => e.role == LocalLyricsFileRole.primary)
            .firstOrNull;
    final translated = await read(
      LocalLyricsFileRole.translation,
      original?.translationPath,
    );
    final romanized = await read(
      LocalLyricsFileRole.romanization,
      original?.romanizationPath,
    );
    final merged = attachLyricSidecars(
      lines,
      translation: translated,
      romanization: romanized,
    );
    final languages = original?.translations;
    if (languages == null || languages.isEmpty) return merged;
    final companion = <String, List<String?>>{};
    for (final entry in languages.entries.take(8)) {
      companion[entry.key] = alignLyricCompanion(
        lines,
        await loadFile(entry.value),
        350,
      );
    }
    return [
      for (final (index, line) in merged.indexed)
        line.copyWith(
          alternates: [
            ...line.alternates,
            for (final entry in companion.entries)
              if (entry.value[index] case final value?)
                LyricAlternate('translation', value, language: entry.key),
          ],
        ),
    ];
  }

  Future<LocalLyricsPreview?> _readFile(String trackId, String path) => _quiet(
    () async => (await _library.readLyricsFile(trackId, path)).preview,
  );

  /// 单个来源读失败时跳到下一个来源，不让整首歌没有歌词。
  static Future<T?> _quiet<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (e) {
      debugPrint('lyrics source skipped: ${e.runtimeType}');
      return null;
    }
  }

  /// 将原生时间轴转成播放页用的行。纯文本由 [displayLines] 处理。
  @visibleForTesting
  static List<LyricLine> toLines(LocalLyricsPreview preview) {
    final lrc = preview.format == 'lrc' || preview.format == 'enhancedLrc';
    final romajiFirst =
        lrc &&
        preview.lines.any(
          (row) => LyricLine.readingFirst(
            row.text,
            row.translation,
            row.romanization,
          ),
        );
    final lines = <LyricLine>[
      for (final l in preview.lines)
        if (l.startMs != null) _line(l, lrc: lrc, romajiFirst: romajiFirst),
    ];
    // 原生层已按时间排好；这里再稳定排序一次，防止个别格式乱序。
    mergeSort(lines, compare: (a, b) => a.at.compareTo(b.at));
    return lines;
  }

  static List<LyricAlternate> _alternates(LocalLyricsLine l) => [
    for (final row in l.alternateTexts)
      LyricAlternate(row.role, row.text, language: row.language),
    if (l.kana case final kana? when kana.isNotEmpty)
      LyricAlternate('kana', kana),
  ];
  static LyricLine _line(
    LocalLyricsLine l, {
    required bool lrc,
    required bool romajiFirst,
  }) {
    final swap =
        romajiFirst &&
        LyricLine.readingFirst(
          l.text,
          l.translation,
          l.romanization,
          sameOrderInJapaneseRows: true,
        );
    final alternates = _alternates(l);
    final at = Duration(milliseconds: l.startMs!);
    final end = l.endMs == null ? null : Duration(milliseconds: l.endMs!);
    final words = [
      for (final w in l.words)
        if (w.text.isNotEmpty)
          LyricWord(
            Duration(milliseconds: w.startMs),
            w.text,
            end: w.endMs == null ? null : Duration(milliseconds: w.endMs!),
          ),
    ];
    return LyricLine(
      at,
      l.text,
      words: LyricWord.alignToText(l.text, words),
      romanizationWords:
          LyricWord.alignToText((swap ? l.translation : l.romanization) ?? '', [
            for (final w in l.romanizationWords)
              LyricWord(
                Duration(milliseconds: w.startMs),
                w.text,
                end: w.endMs == null ? null : Duration(milliseconds: w.endMs!),
              ),
          ]),
      end: end,
      speaker: l.speakerId ?? l.speaker,
      background: l.background,
      alternates: alternates,
      translation: swap ? l.romanization : l.translation,
      untaggedLrcPair:
          lrc &&
          l.translation != null &&
          l.romanization == null &&
          alternates.isEmpty,
      romanization: swap ? l.translation : l.romanization,
    );
  }
}
