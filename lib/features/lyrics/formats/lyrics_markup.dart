/// 各歌词格式共用的时间与标记处理，对应旧版 `EchoLyricsParser` 的内部工具。
library;

final _clock = RegExp(r'^(?:(\d{1,3}):)?(\d{1,2}):(\d{1,2})(?:\.(\d{1,3}))?$');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[A-Za-z]+);');
final _tag = RegExp(r'<[^>]+>');
final _br = RegExp(r'<br\s*/?>', caseSensitive: false);

/// `hh:mm:ss.fff`、`mm:ss,ff`、`12.5s`、`300ms` 等写法转毫秒；读不出时为 0。
int parseClockMs(String raw) {
  final v = raw.trim();
  if (v.toLowerCase().endsWith('ms')) {
    final n = double.tryParse(v.substring(0, v.length - 2));
    return n == null ? 0 : safeMs(n);
  }
  if (v.toLowerCase().endsWith('s')) {
    final n = double.tryParse(v.substring(0, v.length - 1));
    return n == null ? 0 : safeMs(n * 1000);
  }
  final m = _clock.firstMatch(v.replaceAll(',', '.'));
  if (m == null) return 0;
  final h = int.tryParse(m[1] ?? '') ?? 0;
  final min = int.parse(m[2]!);
  final s = int.parse(m[3]!);
  return h * 3600000 + min * 60000 + s * 1000 + fractionMs(m[4] ?? '');
}

/// 一位小数按十分之一秒，两位按百分之一秒，三位按毫秒。
int fractionMs(String f) => switch (f.length) {
  0 => 0,
  1 => int.parse(f) * 100,
  2 => int.parse(f) * 10,
  _ => int.parse(f.substring(0, 3)),
};

String stripTags(String v) => v.replaceAll(_br, '\n').replaceAll(_tag, '');

String decodeEntities(String v) => v.replaceAllMapped(_entity, (m) {
  final e = m[1]!;
  switch (e) {
    case 'amp':
      return '&';
    case 'lt':
      return '<';
    case 'gt':
      return '>';
    case 'quot':
      return '"';
    case 'apos':
      return "'";
    case 'nbsp':
      return ' ';
  }
  final code = e.startsWith('#x') || e.startsWith('#X')
      ? int.tryParse(e.substring(2), radix: 16)
      : e.startsWith('#')
      ? int.tryParse(e.substring(1))
      : null;
  if (code == null || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
    return m[0]!;
  }
  return String.fromCharCode(code);
});

/// 按空行分块，用于 SRT、VTT、SBV。
List<List<String>> textBlocks(String text) => text
    .replaceAll('\r\n', '\n')
    .split(RegExp(r'\n[ \t]*\n'))
    .map((b) => b.trim().split('\n'))
    .where((rows) => rows.isNotEmpty && rows.first.isNotEmpty)
    .toList();

/// 歌词时间上限。超过的按上限处理，避免换算成 [Duration] 时溢出成负数。
const maxLyricsMs = 100 * 3600 * 1000;

/// 小数毫秒转整数：非数、负数归零，无穷大和过大的值夹到 [maxLyricsMs]。
int safeMs(double v) {
  if (v.isNaN || v <= 0) return 0;
  if (v >= maxLyricsMs) return maxLyricsMs;
  return v.toInt();
}

Duration ms(int v) =>
    Duration(milliseconds: v < 0 ? 0 : (v > maxLyricsMs ? maxLyricsMs : v));
