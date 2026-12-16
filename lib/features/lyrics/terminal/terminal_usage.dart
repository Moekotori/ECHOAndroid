/// 终端样式里的玩笑账单，不涉及真实花费：新听到的音频按输入计，
/// 回放过的按缓存读取计，每唱到一行按输出计。移植自 PC 端 `terminal_code/usage.rs`。
class TerminalUsage {
  static const model = 'listener-4.5';
  static const tokensPerSecond = 4096;

  /// 每百万 token 的美元价：输入、输出、缓存读取。
  static const _price = (3.0, 15.0, .3);

  /// 更大的跳变是拖动进度，不算播放。
  static const _maxStepMs = 2000;

  final _started = DateTime.now();
  int _inputMs = 0, _cacheMs = 0, _output = 0;

  /// 本曲听到过的最远位置，之前的部分再听算回放。
  int _mark = 0;
  int? _last, _line;
  int compactions = 0;

  void advance(Duration position, bool playing) {
    final p = position.inMilliseconds;
    final last = _last;
    if (playing && last != null && p > last && p - last <= _maxStepMs) {
      final fresh = (p - (_mark > last ? _mark : last)).clamp(0, p - last);
      _inputMs += fresh;
      _cacheMs += p - last - fresh;
    }
    if (p > _mark) _mark = p;
    _last = p;
  }

  /// 某行成为当前行时计一次输出。
  void sing(int? line, String text) {
    if (line != null && line != _line) {
      final units = text.runes.fold(0, (n, r) => n + (r < 128 ? 1 : 4));
      _output += (units + 3) ~/ 4 + 1;
    }
    _line = line;
  }

  /// 换曲；有上一首的内容可压缩时返回 true。
  bool compact() {
    final had = _mark > 0;
    if (had) compactions++;
    _mark = 0;
    _last = null;
    _line = null;
    return had;
  }

  int get input => _inputMs * tokensPerSecond ~/ 1000;
  int get cache => _cacheMs * tokensPerSecond ~/ 1000;
  int get output => _output;
  int get listenedMs => _inputMs + _cacheMs;
  Duration get wall => DateTime.now().difference(_started);

  double get cost =>
      (input * _price.$1 + output * _price.$2 + cache * _price.$3) / 1e6;
}

String dollars(double v) => '\$${v.toStringAsFixed(v < 1 ? 4 : 2)}';

String shortCount(int n) => n >= 1000000
    ? '${(n / 1e6).toStringAsFixed(1)}m'
    : n >= 1000
    ? '${(n / 1e3).toStringAsFixed(1)}k'
    : '$n';

String commaCount(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String stamp(Duration d, {bool exact = false}) {
  final ms = d.inMilliseconds.clamp(0, 1 << 40);
  final m = (ms ~/ 60000).toString().padLeft(2, '0');
  final s = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  return exact ? '$m:$s.${(ms % 1000).toString().padLeft(3, '0')}' : '$m:$s';
}

String spanText(Duration d) {
  final s = d.inSeconds;
  return s >= 3600
      ? '${s ~/ 3600}h ${s ~/ 60 % 60}m ${s % 60}s'
      : s >= 60
      ? '${s ~/ 60}m ${s % 60}s'
      : '${s}s';
}
