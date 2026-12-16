import 'lyric_line.dart';

/// Affine correction in track time. A manual offset is applied separately.
class LyricCalibration {
  const LyricCalibration({
    required this.lyricStart,
    required this.lyricEnd,
    required this.audioStart,
    required this.audioEnd,
  });

  static LyricCalibration? fromMap(Map<String, Object?>? values) {
    if (values case {
      'lyricStart': final int start,
      'lyricEnd': final int end,
      'audioStart': final int first,
      'audioEnd': final int second,
    } when end > start && second > first) {
      return LyricCalibration(
        lyricStart: start,
        lyricEnd: end,
        audioStart: first,
        audioEnd: second,
      );
    }
    return null;
  }

  final int lyricStart, lyricEnd, audioStart, audioEnd;

  double get scale => (audioEnd - audioStart) / (lyricEnd - lyricStart);
  int correct(int ms) => audioStart + ((ms - lyricStart) * scale).round();
  int original(int ms) => lyricStart + ((ms - audioStart) / scale).round();

  // A replacement lyric source may use a different timeline for the same song.
  bool matches(List<LyricLine> lines) => [lyricStart, lyricEnd].every(
    (anchor) => lines.any(
      (line) =>
          !line.background &&
          !line.at.isNegative &&
          ((line.sourceAt ?? line.at).inMilliseconds - anchor).abs() <= 1,
    ),
  );

  Map<String, int> toMap() => {
    'lyricStart': lyricStart,
    'lyricEnd': lyricEnd,
    'audioStart': audioStart,
    'audioEnd': audioEnd,
  };
}
