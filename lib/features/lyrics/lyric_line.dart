import 'package:material_ui/material_ui.dart';

@immutable
class LyricAlternate {
  const LyricAlternate(this.role, this.text, {this.language});
  final String role, text;
  final String? language;

  static LyricAlternate? fromMap(Object? value) => switch (value) {
    {
      'role': final String role,
      'text': final String text,
      'language': final String language,
    } =>
      LyricAlternate(role, text, language: language),
    {'role': final String role, 'text': final String text} => LyricAlternate(
      role,
      text,
    ),
    _ => null,
  };
}

/// 逐字歌词里的一个词（中文通常一字一词）。
///
/// 语义与旧 Android `EchoLyricWord` 相同：[end] 缺省时到下一个词开始为止，
/// 最后一个词缺省时到行尾。
@immutable
class LyricWord {
  const LyricWord(this.start, this.text, {this.end});
  final Duration start;
  final Duration? end;
  final String text;

  static final _visibleText = RegExp(r'\S+', unicode: true);

  /// Preserve the supplied text and timings when only spacing differs.
  static List<LyricWord> alignToText(String text, List<LyricWord> words) {
    if (words.isEmpty || words.map((word) => word.text).join() == text) {
      return words;
    }
    final chunks = [
      for (final word in words)
        (word, _visibleText.allMatches(word.text).map((m) => m[0]!).join()),
    ].where((chunk) => chunk.$2.isNotEmpty).toList();
    final visible = _visibleText.allMatches(text).toList();
    if (chunks.map((chunk) => chunk.$2).join() !=
        visible.map((match) => match[0]!).join()) {
      return const [];
    }
    final offsets = [
      for (final match in visible)
        for (var index = match.start; index < match.end; index++) index,
    ];
    final aligned = <LyricWord>[];
    var cursor = 0;
    var consumed = 0;
    for (final (word, content) in chunks) {
      consumed += content.length;
      final end = consumed == offsets.length ? text.length : offsets[consumed];
      aligned.add(
        LyricWord(word.start, text.substring(cursor, end), end: word.end),
      );
      cursor = end;
    }
    return aligned;
  }
}

/// 一行带时间的歌词。样式按需读取各字段。
@immutable
class LyricLine {
  static const untimed = Duration(milliseconds: -1);

  const LyricLine(
    this.at,
    this.text, {
    this.words = const [],
    this.translation,
    this.romanization,
    this.romanizationWords = const [],
    this.end,
    this.speaker,
    this.background = false,
    this.sourceAt,
    this.alternates = const [],
  });

  /// 由逐字时间拼出整行文字。
  LyricLine.timed(
    this.at,
    this.words, {
    this.translation,
    this.romanization,
    this.romanizationWords = const [],
    this.end,
    this.speaker,
    this.background = false,
    this.sourceAt,
    this.alternates = const [],
  }) : text = words.map((w) => w.text).join();

  final Duration at;
  final Duration? sourceAt;
  final List<LyricAlternate> alternates;
  final Duration? end;
  final String? speaker;
  final bool background;
  final String text;

  /// 同一时间的第二行，通常是翻译。
  final String? translation;

  /// 同一时间的第三行，通常是罗马音。
  final String? romanization;

  /// 逐字时间，为空表示只有行时间。有值时各词文字按序拼起来等于 [text]。
  final List<LyricWord> words;
  final List<LyricWord> romanizationWords;

  bool get hasWords => words.isNotEmpty;

  LyricLine copyWith({
    Duration? at,
    String? translation,
    String? romanization,
    List<LyricWord>? romanizationWords,
    List<LyricAlternate>? alternates,
  }) => LyricLine(
    at ?? this.at,
    text,
    words: words,
    end: end,
    speaker: speaker,
    background: background,
    sourceAt: sourceAt,
    alternates: alternates ?? this.alternates,
    translation: translation ?? this.translation,
    romanization: romanization ?? this.romanization,
    romanizationWords: romanizationWords ?? this.romanizationWords,
  );

  LyricLine retimed(Duration Function(Duration) shift) {
    List<LyricWord> move(List<LyricWord> values) => [
      for (final word in values)
        LyricWord(
          shift(word.start),
          word.text,
          end: word.end == null ? null : shift(word.end!),
        ),
    ];
    if (at.isNegative) return this;
    return LyricLine(
      shift(at),
      text,
      sourceAt: sourceAt ?? at,
      alternates: alternates,
      end: end == null ? null : shift(end!),
      speaker: speaker,
      background: background,
      translation: translation,
      romanization: romanization,
      words: move(words),
      romanizationWords: move(romanizationWords),
    );
  }

  /// 去掉翻译或注音（含同类的 [alternates]），其余不变。
  LyricLine withoutCompanions({
    bool translation = false,
    bool romanization = false,
  }) => LyricLine(
    at,
    text,
    words: words,
    end: end,
    speaker: speaker,
    background: background,
    sourceAt: sourceAt,
    alternates: [
      for (final row in alternates)
        if (!(translation && row.role == 'translation') &&
            !(romanization &&
                (row.role == 'romanization' || row.role == 'kana')))
          row,
    ],
    translation: translation ? null : this.translation,
    romanization: romanization ? null : this.romanization,
    romanizationWords: romanization ? const [] : romanizationWords,
  );

  String? translationFor(String language) {
    final translations = alternates.where((row) => row.role == 'translation');
    final requested = language.trim().replaceAll('_', '-').toLowerCase();
    if (requested.isNotEmpty) {
      String key(LyricAlternate row) =>
          row.language?.replaceAll('_', '-').toLowerCase() ?? '';
      final exact = translations
          .where((row) => key(row) == requested)
          .firstOrNull;
      final base = translations
          .where(
            (row) => key(row).split('-').first == requested.split('-').first,
          )
          .firstOrNull;
      if (exact != null || base != null) return (exact ?? base)!.text;
    }
    return translation ?? translations.firstOrNull?.text;
  }

  /// 双行显示时优先使用所选语言的译文，缺失或与原文重复时再用注音。
  String? secondaryCaption(String language) {
    final original = text.trim();
    for (final value in [translationFor(language), pronunciation]) {
      final candidate = value?.trim();
      if (candidate != null && candidate.isNotEmpty && candidate != original) {
        return candidate;
      }
    }
    return null;
  }

  String? get pronunciation =>
      romanization ??
      alternates
          .where((row) => row.role == 'romanization' || row.role == 'kana')
          .firstOrNull
          ?.text;

  /// Map the lead's UTF-16 offsets to pronunciation syllables once per line.
  /// With no reliable correspondence, keep proportional progress.
  List<double>? pronunciationOffsets() {
    final reading = pronunciation;
    if (reading == null || text.isEmpty || reading.isEmpty) return null;
    final syllables = LyricWord._visibleText.allMatches(reading).toList();
    if (syllables.length < 2) return null;
    final units = <(int, int)>[];
    if (words.isNotEmpty && words.length == syllables.length) {
      var start = 0;
      for (final word in words) {
        final end = start + word.text.length;
        if (end <= start || end > text.length) return null;
        units.add((start, end));
        start = end;
      }
    } else {
      for (final match in _pronouncedUnits.allMatches(text)) {
        units.add((match.start, match.end));
      }
    }
    if (units.length != syllables.length) return null;
    final offsets = List<double>.filled(text.length + 1, 0);
    var previous = 0;
    for (var i = 0; i < units.length; i++) {
      final (start, end) = units[i];
      final target = syllables[i].start;
      final next = i + 1 < units.length
          ? syllables[i + 1].start
          : reading.length;
      for (var k = previous; k < start; k++) {
        offsets[k] = target.toDouble();
      }
      for (var k = start; k <= end; k++) {
        offsets[k] = target + (next - target) * (k - start) / (end - start);
      }
      previous = end;
    }
    offsets.fillRange(previous, offsets.length, reading.length.toDouble());
    return offsets;
  }

  static final _pronouncedUnits = RegExp(r'[\p{L}\p{N}]\p{M}*', unicode: true);

  /// 位置 [p] 时已唱到 [text] 的第几个字符（可带小数，表示当前字唱到一半）。
  ///
  /// [lineEnd] 是下一行的开始时间，用来补最后一个词缺省的结束时间。
  /// 按 UTF-16 下标计，与 `TextPainter` 的光标位置一致。
  double sungChars(Duration p, {Duration? lineEnd}) =>
      _progress(words, p, lineEnd);
  double pronouncedChars(Duration p, {Duration? lineEnd}) =>
      _progress(romanizationWords, p, lineEnd);

  double _progress(List<LyricWord> words, Duration p, Duration? lineEnd) {
    var done = 0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (p < w.start) return done.toDouble();
      final end =
          w.end ??
          (i + 1 < words.length ? words[i + 1].start : null) ??
          lineEnd ??
          this.end ??
          w.start + const Duration(milliseconds: 600);
      final span = (end - w.start).inMicroseconds;
      if (span > 0 && p < end) {
        final t = (p - w.start).inMicroseconds / span;
        return done + w.text.length * t;
      }
      done += w.text.length;
    }
    return done.toDouble();
  }

  /// 拖长的尾音：平均每个字唱满 [atLeast] 的词，返回其中各字的 UTF-16 下标。
  ///
  /// 只看写明的结束时间或下一个词的开始；缺省到行尾的最后一个词不算，
  /// 以免间奏前的最后一个字被当成长音。
  Set<int> heldChars({Duration atLeast = const Duration(milliseconds: 800)}) {
    final held = <int>{};
    var at = 0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      final end = w.end ?? (i + 1 < words.length ? words[i + 1].start : null);
      final n = w.text.length;
      if (end != null && n > 0 && (end - w.start) ~/ n >= atLeast) {
        for (var k = 0; k < n; k++) {
          held.add(at + k);
        }
      }
      at += n;
    }
    return held;
  }
}
