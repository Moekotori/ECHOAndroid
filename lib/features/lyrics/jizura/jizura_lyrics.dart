import '../lyric_line.dart';

/// 把 ECHO 的歌词行写成 JIZURA 读的 LRC：一行一个时间标签，翻译作为 `|` 后的副文字。
///
/// JIZURA 歌词里 `/`（手动断句）、`*`（强调）、`|`（副文字）和行首 `#`（注释）有特殊含义，
/// 歌词原文里的这些字符换成全角，按字面显示。没有行时间的歌词、和声行和空行不写入。
String jizuraLrc(List<LyricLine> lines, {bool translation = false}) {
  final out = StringBuffer();
  for (final line in lines) {
    if (line.at.isNegative || line.background) continue;
    final text = _literal(line.text);
    if (text.isEmpty) continue;
    out
      ..write(_stamp(line.at))
      ..write(text);
    final note = translation ? _literal(line.translation ?? '') : '';
    if (note.isNotEmpty) out.write('|$note');
    out.write('\n');
  }
  return out.toString();
}

/// 至少有一行带时间，「Afterglow」才能按歌声排镜头。
bool jizuraCanPlay(List<LyricLine> lines) =>
    lines.any((line) => !line.at.isNegative && line.text.trim().isNotEmpty);

String _literal(String text) {
  var s = text
      .replaceAll('\n', ' ')
      .replaceAll('/', '／')
      .replaceAll('*', '＊')
      .replaceAll('|', '｜')
      .trim();
  if (s.startsWith('#')) s = '＃${s.substring(1)}';
  return s;
}

String _stamp(Duration at) {
  final ms = at.inMilliseconds;
  final minutes = ms ~/ 60000;
  final seconds = (ms % 60000) / 1000;
  return '[${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toStringAsFixed(2).padLeft(5, '0')}]';
}
