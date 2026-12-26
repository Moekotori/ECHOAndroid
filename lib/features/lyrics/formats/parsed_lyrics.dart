import '../lyric_line.dart';

/// 能识别的歌词格式，与旧版 `EchoLyricsFormat` 对应。
enum LyricsFormat {
  lrc('LRC'),
  enhancedLrc('LRC', wordTimed: true),
  lrcx('LRCX'),
  spl('SPL'),
  trc('TRC', wordTimed: true),
  snc('SNC'),
  yrc('YRC', wordTimed: true),
  qrc('QRC', wordTimed: true),
  krc('KRC', wordTimed: true),
  ttml('TTML'),
  srt('SRT'),
  vtt('WebVTT'),
  sbv('SBV'),
  ass('ASS'),
  sami('SAMI'),
  json('JSON'),
  lys('LYS', wordTimed: true),
  lyl('LYL'),
  lqe('LQE'),
  ksc('KSC', wordTimed: true),
  mpl2('MPL2'),
  bcc('BCC'),
  json3('JSON3'),
  srv('SRV'),
  lyricsfile('Lyricsfile'),
  plain('TXT', synced: false);

  const LyricsFormat(this.label, {this.wordTimed = false, this.synced = true});

  /// 界面上显示的格式名。
  final String label;

  /// 格式本身就是逐字格式；其余格式可能部分行带逐字时间。
  final bool wordTimed;

  /// 带时间轴。纯文本没有。
  final bool synced;
}

/// 一份解析好的歌词：格式、按时间排好的行和文件里的标签。
class ParsedLyrics {
  const ParsedLyrics({
    required this.format,
    required this.lines,
    this.metadata = const {},
  });

  const ParsedLyrics.empty()
    : format = LyricsFormat.plain,
      lines = const [],
      metadata = const {};

  final LyricsFormat format;
  final List<LyricLine> lines;

  /// 标签名一律小写，例如 `ti`、`ar`。
  final Map<String, String> metadata;

  bool get isEmpty => lines.isEmpty;
  bool get synced => format.synced && lines.any((line) => !line.at.isNegative);
  bool get hasWords => lines.any((l) => l.hasWords);
  bool get hasTranslation => lines.any((l) => l.translation != null);
}

/// 无法按识别出的格式解析，例如 XML 结构不完整或 JSON 结构不认识。
class LyricsFormatException implements Exception {
  const LyricsFormatException(this.format, this.message);
  final LyricsFormat? format;
  final String message;
  @override
  String toString() => 'LyricsFormatException(${format?.label}): $message';
}
