final class LocalTrackLyrics {
  LocalTrackLyrics.fromMap(Map<Object?, Object?> value)
    : embedded = _optionalMap(value['embedded'], LocalLyricsDocument.fromMap),
      embeddedReadFailed = value['embeddedReadFailed'] as bool,
      files = _decodeList(value['files'], LocalLyricsFile.fromMap),
      directoryComplete = value['directoryComplete'] as bool;

  final LocalLyricsDocument? embedded;
  final bool embeddedReadFailed;
  final List<LocalLyricsFile> files;
  final bool directoryComplete;
}

enum LocalLyricsFileRole { primary, translation, romanization }

final class LocalLyricsFile {
  LocalLyricsFile.fromMap(Map<Object?, Object?> value)
    : path = value['path'] as String,
      role = LocalLyricsFileRole.values.byName(value['role'] as String),
      hasCompanions = value.containsKey('translationPath'),
      translationPath = value['translationPath'] as String?,
      romanizationPath = value['romanizationPath'] as String?,
      translations = (value['translations'] as Map? ?? const {})
          .cast<String, String>();

  /// Relative name within the track directory, including `lyrics/` if present.
  final String path;
  final LocalLyricsFileRole role;
  final bool hasCompanions;
  final String? translationPath, romanizationPath;
  final Map<String, String> translations;
}

final class LocalLyricsDocument {
  LocalLyricsDocument.fromMap(Map<Object?, Object?> value)
    : name = value['name'] as String,
      text = value['text'] as String,
      preview = _optionalMap(value['preview'], LocalLyricsPreview.fromMap),
      encoding = value['encoding'] as String?,
      lossy = value['lossy'] as bool;

  final String name;
  final String text;
  final LocalLyricsPreview? preview;
  final String? encoding;
  final bool lossy;
}

final class LocalLyricsCandidate {
  LocalLyricsCandidate.fromMap(Map<Object?, Object?> map)
    : title = map['title'] as String,
      artist = map['artist'] as String,
      album = map['album'] as String? ?? '',
      source = map['source'] as String? ?? '',
      durationMs = (map['durationMs'] as num?)?.toInt() ?? 0,
      lyrics = LocalLyricsDocument.fromMap(map);

  final String title, artist, album, source;
  final int durationMs;
  final LocalLyricsDocument lyrics;
}

final class LocalLyricsPreview {
  LocalLyricsPreview.fromMap(Map<Object?, Object?> value)
    : format = value['format'] as String,
      synced = value['synced'] as bool,
      offsetMs = value['offsetMs'] as int,
      metadata = Map.unmodifiable(
        (value['metadata'] as Map<Object?, Object?>).cast<String, String>(),
      ),
      lines = _decodeList(value['lines'], LocalLyricsLine.fromMap);

  final String format;
  final bool synced;

  /// Parsed timestamps already include the source offset.
  final int offsetMs;
  final Map<String, String> metadata;
  final List<LocalLyricsLine> lines;
}

final class LocalLyricsLine {
  LocalLyricsLine.fromMap(Map<Object?, Object?> value)
    : startMs = value['startMs'] as int?,
      endMs = value['endMs'] as int?,
      text = value['text'] as String,
      translation = value['translation'] as String?,
      romanization = value['romanization'] as String?,
      kana = value['kana'] as String?,
      speaker = value['speaker'] as String?,
      speakerId = value['speakerId'] as String?,
      background = value['background'] as bool,
      words = _decodeList(value['words'], LocalLyricsWord.fromMap),
      romanizationWords = _decodeList(
        value['romanizationWords'] ?? const [],
        LocalLyricsWord.fromMap,
      ),
      alternateTexts = _decodeList(
        value['alternateTexts'],
        LocalLyricsAlternateText.fromMap,
      );

  final int? startMs;
  final int? endMs;
  final String text;
  final String? translation;
  final String? romanization;
  final String? kana;
  final String? speaker;
  final String? speakerId;
  final bool background;
  final List<LocalLyricsWord> words, romanizationWords;
  final List<LocalLyricsAlternateText> alternateTexts;
}

final class LocalLyricsWord {
  LocalLyricsWord.fromMap(Map<Object?, Object?> value)
    : startMs = value['startMs'] as int,
      endMs = value['endMs'] as int?,
      text = value['text'] as String;

  final int startMs;
  final int? endMs;
  final String text;
}

final class LocalLyricsAlternateText {
  LocalLyricsAlternateText.fromMap(Map<Object?, Object?> value)
    : role = value['role'] as String,
      text = value['text'] as String,
      language = value['language'] as String?;

  final String role;
  final String text;
  final String? language;
}

T? _optionalMap<T>(Object? value, T Function(Map<Object?, Object?>) decode) =>
    value == null ? null : decode(value as Map<Object?, Object?>);

List<T> _decodeList<T>(
  Object? value,
  T Function(Map<Object?, Object?>) decode,
) => List.unmodifiable(
  (value as List<Object?>).map((item) => decode(item as Map<Object?, Object?>)),
);
