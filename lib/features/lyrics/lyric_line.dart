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
    this.untaggedLrcPair = false,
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
    this.untaggedLrcPair = false,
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

  /// LRC 同一时间只有原文和一行未标明角色的文字。
  final bool untaggedLrcPair;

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
    untaggedLrcPair:
        untaggedLrcPair &&
        (translation == null || translation == this.translation),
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
      untaggedLrcPair: untaggedLrcPair,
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
    untaggedLrcPair: !translation && untaggedLrcPair,
    romanization: romanization ? null : this.romanization,
    romanizationWords: romanization ? const [] : romanizationWords,
  );

  String? translationFor(String language) {
    bool usable(String? value) =>
        value != null && value.trim().isNotEmpty && value.trim() != text.trim();
    final reading = pronunciation?.trim();
    final translations = alternates.where(
      (row) =>
          row.role == 'translation' &&
          usable(row.text) &&
          row.text.trim() != reading,
    );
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
    if (usable(translation) && translation!.trim() != reading) {
      return translation;
    }
    // A sidecar may supply a real translation after a source duplicated
    // the reading in both fields. Prefer it to repeating the pronunciation.
    return translations.firstOrNull?.text ??
        (usable(translation) ? translation : null);
  }

  static final _kana = RegExp(r'[ぁ-ヿ]');
  static final _han = RegExp(r'[一-鿿]');
  static final _latin = RegExp(r'[a-zA-Z]');
  static final _readingPunctuation = RegExp(
    r'^[，。！、？；：,.!?:;「」“”()（）]+|[，。！、？；：,.!?:;「」“”()（）]+$',
  );
  static final _tone = RegExp(r'[1-9]$');
  static final _syllable = RegExp(
    r'^(?:(?:gw|kw|ng|[bpmfdtnlgkhwzcsjy])?(?:aa?|e|i|o|u|oe|eo|yu)(?:i|u|ng|[mnptk])?|ng|m)[1-9]?$',
    caseSensitive: false,
  );

  // 双行歌词的第二行可能是读音。只在显示时推断，保留原有的翻译和时间。
  bool get translationIsReading {
    final value = translation;
    if (value == null ||
        pronunciation != null ||
        alternates.isNotEmpty ||
        _latin.hasMatch(text)) {
      return false;
    }
    if (_kana.hasMatch(text)) {
      return untaggedLrcPair && _matchesRomaji(value);
    }
    final count = _han.allMatches(text).length;
    if (count == 0) return false;
    final syllables = LyricWord._visibleText
        .allMatches(value)
        .map((m) => m[0]!.replaceAll(_readingPunctuation, ''))
        .where((s) => s.isNotEmpty)
        .toList();
    return syllables.length == count &&
        (count >= 3 || syllables.every(_tone.hasMatch)) &&
        syllables.every(_syllable.hasMatch);
  }

  // 每个字有独立的读音时，逐个核对假名。仅凭拉丁字母的拼法会把
  // “I see you” 等英文译文也当成罗马音。汉字可对应多个音拍。
  static final _kanaReadings =
      ('あa いi うu えe おo かka きki くku けke こko がga ぎgi ぐgu げge ごgo '
              'さsa しshi すsu せse そso ざza じji ずzu ぜze ぞzo '
              'たta ちchi つtsu てte とto だda ぢji づzu でde どdo '
              'なna にni ぬnu ねne のno はha ひhi ふfu へhe ほho '
              'ばba びbi ぶbu べbe ぼbo ぱpa ぴpi ぷpu ぺpe ぽpo '
              'まma みmi むmu めme もmo やya ゆyu よyo らra りri るru れre ろro '
              'わwa をwo んn はwa へe をo')
          .split(' ')
          .toSet();
  static final _mora = RegExp(
    r'[kgsztdnhbpmrwjf]?[aiueo]|[kgtdnhbpmr]?y[auo]|sh[aiuo]|ch[aiuo]|tsu|n',
  );

  bool _matchesRomaji(String value) {
    final readings = LyricWord._visibleText.allMatches(value).iterator;
    var units = 0;
    var kanaCount = 0;
    var longReadings = 0;
    for (final match in _pronouncedUnits.allMatches(text)) {
      if (!readings.moveNext()) return false;
      final reading = readings.current[0]!
          .replaceAll(_readingPunctuation, '')
          .toLowerCase();
      if (reading.isEmpty) return false;
      units++;
      final unit = match[0]!;
      if (_han.hasMatch(unit)) {
        var offset = 0;
        var vowels = 0;
        while (offset < reading.length) {
          final mora = _mora.matchAsPrefix(reading, offset);
          if (mora == null) return false;
          offset = mora.end;
          if (mora[0] != 'n') vowels++;
        }
        if (vowels == 0) return false;
        if (vowels > 1) longReadings++;
        continue;
      }
      final kana = unit.codeUnitAt(0);
      final hiragana = kana >= 0x30a1 && kana <= 0x30f6
          ? String.fromCharCode(kana - 0x60)
          : unit;
      if (!_kanaReadings.contains(hiragana + reading)) return false;
      kanaCount++;
    }
    if (units < 3 || readings.moveNext()) return false;
    // 单靠 no、to 等短词会误判 Man to Man 等译文，另需两个含多个元音的读音。
    return kanaCount >= 2 || (kanaCount == 1 && longReadings >= 2);
  }

  // Same-time LRC rows have no role labels. Some Japanese files put romaji
  // before the Chinese translation. Never infer roles on tagged documents.
  static bool readingFirst(
    String lead,
    String? second,
    String? third, {
    bool sameOrderInJapaneseRows = false,
  }) =>
      second != null &&
      third != null &&
      (_kana.hasMatch(lead) ||
          sameOrderInJapaneseRows && _han.hasMatch(lead)) &&
      _latin.hasMatch(second) &&
      !_han.hasMatch(second) &&
      !_kana.hasMatch(second) &&
      _han.hasMatch(third) &&
      !_kana.hasMatch(third);

  bool get latinLead =>
      _latin.hasMatch(text) && !_han.hasMatch(text) && !_kana.hasMatch(text);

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

  String? get pronunciation {
    bool usable(String? value) =>
        value != null && value.trim().isNotEmpty && value.trim() != text.trim();
    if (usable(romanization)) return romanization;
    for (final row in alternates) {
      if ((row.role == 'romanization' || row.role == 'kana') &&
          usable(row.text)) {
        return row.text;
      }
    }
    return null;
  }

  String? get displayReading =>
      pronunciation ?? (translationIsReading ? translation : null);

  /// Show an inferred two-row reading under either applicable switch. Keep
  /// tagged translations separate and preserve offsets in the supplied text.
  List<String> companions({
    required bool showPronunciation,
    required bool showTranslation,
    String language = '',
  }) {
    final reading = showPronunciation ? displayReading : null;
    final translated = showTranslation ? translationFor(language) : null;
    return [
      ?reading,
      if (translated != null && translated.trim() != reading?.trim())
        translated,
    ];
  }

  /// Map the lead's UTF-16 offsets to pronunciation syllables once per line.
  /// With no reliable correspondence, keep proportional progress.
  List<double>? pronunciationOffsets() {
    final reading = displayReading;
    if (reading == null || text.isEmpty || reading.isEmpty) return null;
    final syllables = LyricWord._visibleText.allMatches(reading).toList();
    if (syllables.length < 2) return null;
    final units = <(int, int)>[];
    // 日文双行按字推断。时间块可能合并多个字，也可能单独包含标点。
    final inferredRomaji = pronunciation == null && _kana.hasMatch(text);
    if (!inferredRomaji &&
        words.isNotEmpty &&
        words.length == syllables.length) {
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

  /// Interpolate between cached syllable boundaries without tokenizing the
  /// reading on every frame. Use proportional progress for unmatched rows.
  double readingProgress(double sung, int length, List<double>? offsets) {
    if (text.isEmpty || length == 0) return 0;
    final chars = sung.clamp(0.0, text.length.toDouble());
    if (offsets == null ||
        offsets.length != text.length + 1 ||
        offsets.last != length) {
      return chars * length / text.length;
    }
    final at = chars.floor();
    if (at == text.length) return offsets.last;
    return offsets[at] + (offsets[at + 1] - offsets[at]) * (chars - at);
  }

  /// 位置 [p] 时已唱到 [text] 的第几个字符（可带小数，表示当前字唱到一半）。
  ///
  /// [lineEnd] 是下一行的开始时间，用来补最后一个词缺省的结束时间。
  /// 按 UTF-16 下标计，与 `TextPainter` 的光标位置一致。
  double sungChars(Duration p, {Duration? lineEnd}) =>
      wordProgress(p, lineEnd: lineEnd).chars;
  double pronouncedChars(Duration p, {Duration? lineEnd}) =>
      wordProgress(p, lineEnd: lineEnd, pronunciation: true).chars;

  /// A word may end well before the next word starts. Report that boundary
  /// during the same pass that computes the UTF-16 highlight position.
  ({double chars, bool moving, Duration? resumeAt}) wordProgress(
    Duration p, {
    Duration? lineEnd,
    bool pronunciation = false,
  }) {
    final words = pronunciation ? romanizationWords : this.words;
    var done = 0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (p < w.start) {
        return (chars: done.toDouble(), moving: false, resumeAt: w.start);
      }
      final end =
          w.end ??
          (i + 1 < words.length ? words[i + 1].start : null) ??
          lineEnd ??
          this.end ??
          w.start + const Duration(milliseconds: 600);
      if (p < end) {
        final start = w.start.inMicroseconds;
        final t = (p.inMicroseconds - start) / (end.inMicroseconds - start);
        return (chars: done + w.text.length * t, moving: true, resumeAt: null);
      }
      done += w.text.length;
    }
    return (chars: done.toDouble(), moving: false, resumeAt: null);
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
