import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import '../library/track.dart';

/// 可编辑的标签字段，与旧版 `EchoTrackMetadataUpdate` 对齐。
enum TagField {
  title,
  artist,
  composer,
  album,
  albumArtist,
  trackNumber,
  discNumber,
  year,
  genre,
  trackGain,
  albumGain,
  lyrics;

  bool get numeric => this == trackNumber || this == discNumber || this == year;
  bool get required => this == title || this == artist;
  String? get replayGainKey => switch (this) {
    trackGain => LocalTrackTags.replayGainTrackKey,
    albumGain => LocalTrackTags.replayGainAlbumKey,
    _ => null,
  };
}

/// 字段校验结果。界面按它显示说明文字，保存按钮按它是否可用。
enum TagProblem {
  required,
  number,
  year,
  textLength,
  invalidText,
  lyricsLength,
  replayGain,
}

final _decimalDigits = RegExp(r'^[0-9]+$');
final _gainPattern = RegExp(
  r'^([+−-]?(?:[0-9]+(?:[.,][0-9]*)?|[.,][0-9]+))(?:\s*dB)?$',
  caseSensitive: false,
);

double? parseTagReplayGain(String value) {
  final number = _gainPattern.firstMatch(value.trim())?.group(1);
  return number == null
      ? null
      : double.tryParse(number.replaceAll('−', '-').replaceAll(',', '.'));
}

/// 标签写到哪里：普通本机文件写回内嵌标签；CUE 分轨和截取片段只改曲库索引。
enum TagWriteTarget { file, indexOnly }

/// 一首曲目的标签快照。[TagDraft] 以它为原值比较改动。
@immutable
class TagValues {
  const TagValues(
    this._values, {
    this.hasEmbeddedArtwork,
    this.extraTags = const {},
    this.extraTagOrigins = const {},
    this.opusTags = false,
  });

  /// 曲目模型里已有的字段；其余字段待原生层读完整标签后补齐。
  factory TagValues.fromTrack(Track t) => TagValues({
    TagField.title: t.title,
    TagField.artist: t.artist,
    TagField.album: t.album,
    if (t.year case final y?) TagField.year: '$y',
  });

  final Map<TagField, String> _values;
  final bool? hasEmbeddedArtwork;
  final Map<String, List<String>> extraTags;
  final Map<String, List<String>> extraTagOrigins;
  final bool opusTags;

  String operator [](TagField f) => _values[f] ?? '';

  TagValues copyWith(TagField f, String value) => withAll({f: value});

  TagValues withAll(Map<TagField, String> more) => TagValues(
    {..._values, ...more},
    hasEmbeddedArtwork: hasEmbeddedArtwork,
    extraTags: extraTags,
    extraTagOrigins: extraTagOrigins,
    opusTags: opusTags,
  );
}

/// 编辑中的标签：原值、当前值、校验和改动计数。封面单独记一个待换的标记。
class TagDraft extends ChangeNotifier {
  TagDraft(this.original, {required this.target, this.format = ''})
    : _current = original;

  final TagValues original;
  final TagWriteTarget target;

  /// 文件格式，用于说明「保存到 FLAC 文件」。
  final String format;

  TagValues _current;
  int? _coverSeed;
  Uint8List? _coverBytes;
  bool _removeArtwork = false;
  bool _saving = false;
  final _extraEdits = <String, List<String>>{};

  bool get saving => _saving;

  void beginSave() => _saving = true;

  void endSave() => _saving = false;

  TagValues get values => _current;
  String operator [](TagField f) => _current[f];
  Map<String, List<String>> get extraEdits => Map.unmodifiable(_extraEdits);
  List<String> extra(String key) =>
      _extraEdits[key] ?? original.extraTags[key] ?? const [];

  void setExtra(String key, List<String> values) {
    if (_saving || listEquals(extra(key), values)) return;
    if (listEquals(original.extraTags[key] ?? const [], values)) {
      _extraEdits.remove(key);
    } else {
      _extraEdits[key] = List.unmodifiable(values);
    }
    notifyListeners();
  }

  /// 换过的封面（样例用生成封面的种子表示），没换时为空。
  int? get coverSeed => _coverSeed;
  Uint8List? get coverBytes => _coverBytes;
  bool get removeArtwork => _removeArtwork;
  bool get coverChanged =>
      _coverSeed != null || _coverBytes != null || _removeArtwork;

  void replaceCover(Uint8List bytes) {
    if (_saving) return;
    _removeArtwork = false;
    _coverSeed = null;
    _coverBytes = bytes;
    notifyListeners();
  }

  void clearCover() {
    if (_saving || _removeArtwork) return;
    _coverSeed = null;
    _coverBytes = null;
    _removeArtwork = true;
    notifyListeners();
  }

  void revertCover() {
    if (_saving || !coverChanged) return;
    _coverSeed = null;
    _coverBytes = null;
    _removeArtwork = false;
    notifyListeners();
  }

  void set(TagField f, String value) {
    if (_saving || _current[f] == value) return;
    _current = _current.copyWith(f, value);
    notifyListeners();
  }

  void revert(TagField f) => set(f, original[f]);

  void changeCover(int seed) {
    if (_saving) return;
    _removeArtwork = false;
    _coverBytes = null;
    _coverSeed = seed;
    notifyListeners();
  }

  bool changed(TagField f) => _current[f] != original[f];

  int get changeCount =>
      TagField.values.where(changed).length +
      _extraEdits.length +
      (coverChanged ? 1 : 0);

  bool get dirty => changeCount > 0;

  TagProblem? problem(TagField f) {
    if (!changed(f)) return null;
    final raw = _current[f];
    if (raw.contains('\u0000')) return TagProblem.invalidText;
    if (f == TagField.lyrics) {
      return raw.length > LocalTrackTags.maxLyricsLength
          ? TagProblem.lyricsLength
          : null;
    }
    final v = raw.trim();
    if (f.required && v.isEmpty) return TagProblem.required;
    if (f.replayGainKey != null) {
      if (v.isEmpty) return null;
      final db = parseTagReplayGain(v);
      return db == null ||
              !db.isFinite ||
              db < LocalTrackTags.minReplayGainDb ||
              db > LocalTrackTags.maxReplayGainDb
          ? TagProblem.replayGain
          : null;
    }
    if (!f.numeric) {
      return v.length > LocalTrackTags.maxTextLength
          ? TagProblem.textLength
          : null;
    }
    if (v.isEmpty) return null;
    final n = int.tryParse(v);
    final max = switch (f) {
      TagField.year => 9999,
      _ when const ['M4A', 'MP4', 'ALAC'].contains(format.toUpperCase()) =>
        65535,
      _ => 0x7fffffff,
    };
    if (!_decimalDigits.hasMatch(v) || n == null || n < 1 || n > max) {
      return f == TagField.year ? TagProblem.year : TagProblem.number;
    }
    return null;
  }

  bool get valid => TagField.values.every((f) => problem(f) == null);

  bool get canSave => !_saving && dirty && valid;
}
