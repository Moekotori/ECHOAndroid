import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:echo_platform/echo_platform.dart';

import '../lyrics/catbot/catbot_signal.dart';

/// CatBot:3 舞台的真实频谱：读原生 PCM 链路的频谱帧（约 10 帧/秒，30 Hz 起 64 段对数频带，dBFS），
/// 在相邻两帧之间按墙上时间插值，柱子不会每 100 ms 跳一次。
///
/// 直通（Bit-Perfect、原生 DSD）和投送到别的设备时没有 PCM 可读，频谱为空，柱子落下。
/// 整首波形和 BPM 暂无来源，留空。
class LiveCatbotSignal extends CatbotSignal {
  LiveCatbotSignal({
    Stream<DspSpectrumFrame?>? frames,
    this.maxAge,
    this.onFrame,
    this.fitSourceBands = false,
  }) : _source = frames ?? watchDspSpectrum();

  /// 没有固定频率刻度的舞台可铺满整个原生频带。CatBot 保留 20 Hz–24 kHz 刻度。
  final bool fitSourceBands;

  /// 频谱舞台在原生通道中断时释放旧帧，避免重复使用最后一次低频冲击。
  final Duration? maxAge;

  /// 供可休眠的舞台在首帧或断流恢复时重新请求绘制。
  final void Function()? onFrame;
  bool get _expired => maxAge != null && _clock.elapsed - _arrived >= maxAge!;
  bool get hasFrame => _to != null && !_expired;

  final Stream<DspSpectrumFrame?> _source;
  StreamSubscription<DspSpectrumFrame?>? _frames;
  final _clock = Stopwatch()..start();

  List<double>? _to;
  Float64List _from = Float64List(0), _current = Float64List(0);
  Float64List _positions = Float64List(0);
  int _maxHz = 20000;
  Duration _arrived = Duration.zero;

  /// 帧间隔，插值用。
  static const _interval = Duration(milliseconds: 100);

  /// 开始或停止读取。页面离屏、应用退到后台时停掉，省掉原生 FFT。
  set listening(bool on) {
    if (on == (_frames != null)) return;
    if (!on) {
      unawaited(_frames?.cancel());
      _frames = null;
      clear();
      return;
    }
    _frames = _source.listen(_receive, onError: (Object _) => _receive(null));
  }

  void dispose() => listening = false;

  void _receive(DspSpectrumFrame? frame) {
    if (frame == null || frame.after.isEmpty || frame.maxHz <= 30) {
      clear();
      return;
    }
    final now = _clock.elapsed;
    final resized = _from.length != frame.after.length;
    final rateChanged = frame.maxHz != _maxHz;
    if (resized || rateChanged) _positions = Float64List(0);
    if (resized) {
      _from = Float64List(frame.after.length);
      _current = Float64List(frame.after.length);
    }
    // 新帧从此刻屏幕上的读数继续插值。改变带数或采样范围时丢掉旧映射。
    _from.setAll(
      0,
      resized || rateChanged || !hasFrame ? frame.after : _blend(now),
    );
    _to = frame.after;
    _maxHz = frame.maxHz;
    _arrived = now;
    onFrame?.call();
  }

  void clear() => _to = null;

  List<double> _blend(Duration now) {
    final to = _to!;
    final t = ((now - _arrived).inMicroseconds / _interval.inMicroseconds)
        .clamp(0.0, 1.0);
    if (t >= 1) return to;
    for (var i = 0; i < to.length; i++) {
      _current[i] = _from[i] + (to[i] - _from[i]) * t;
    }
    return _current;
  }

  // 两边都是对数频率，映射在带数或采样范围变化时才重算。
  void _mapBands(int n, int count) {
    _positions = Float64List(count);
    if (fitSourceBands) {
      final step = (n - 1) / math.max(1, count - 1);
      for (var i = 0; i < count; i++) {
        _positions[i] = math.min(i * step, n - 1.0);
      }
      return;
    }
    final scale = n / math.log(_maxHz / 30);
    final origin = math.log(20 / 30) * scale - .5;
    final step = math.log(1200) * scale / math.max(1, count - 1);
    for (var i = 0; i < count; i++) {
      final pos = origin + i * step;
      _positions[i] = pos < -.5 || pos > n - .5 ? -1 : pos.clamp(0.0, n - 1.0);
    }
  }

  /// −72 dBFS 以下算静音，−10 dBFS 顶满。
  static double _level(double db) =>
      db.isFinite ? ((db + 72) / 62).clamp(0.0, 1.0) : 0;

  @override
  Float32List get waveform => _empty;
  static final _empty = Float32List(0);

  @override
  double? get bpm => null;

  @override
  bool spectrum(Duration at, Float32List out) {
    if (!hasFrame) return false;
    final bands = _blend(_clock.elapsed);
    final n = bands.length;
    if (_positions.length != out.length) _mapBands(n, out.length);
    for (var i = 0; i < out.length; i++) {
      final at = _positions[i];
      if (at < 0) {
        out[i] = 0;
        continue;
      }
      final a = at.floor(), b = math.min(a + 1, n - 1);
      final f = at - a;
      out[i] = _level(bands[a] + (bands[b] - bands[a]) * f);
    }
    return true;
  }

  @override
  double bass(Duration at) {
    if (!hasFrame) return 0;
    final bands = _blend(_clock.elapsed);
    final n = bands.length;
    // 150 Hz 以下的频带平均。
    final top = (math.log(150 / 30) / math.log(_maxHz / 30) * n).ceil().clamp(
      1,
      n,
    );
    var sum = 0.0;
    for (var i = 0; i < top; i++) {
      sum += _level(bands[i]);
    }
    return ((sum / top - .35) / .55).clamp(0.0, 1.0);
  }
}
