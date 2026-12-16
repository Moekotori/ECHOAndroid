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
  LiveCatbotSignal({Stream<DspSpectrumFrame?>? frames})
    : _source = frames ?? watchDspSpectrum();

  final Stream<DspSpectrumFrame?> _source;
  StreamSubscription<DspSpectrumFrame?>? _frames;
  final _clock = Stopwatch()..start();

  List<double>? _from, _to;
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
      _from = _to = null;
      return;
    }
    _frames = _source.listen(_receive, onError: (Object _) => _receive(null));
  }

  void dispose() => listening = false;

  void _receive(DspSpectrumFrame? frame) {
    if (frame == null) {
      _from = _to = null;
      return;
    }
    _from = _to == null ? frame.after : _blend(_clock.elapsed);
    _to = frame.after;
    _maxHz = frame.maxHz;
    _arrived = _clock.elapsed;
  }

  List<double> _blend(Duration now) {
    final from = _from, to = _to!;
    if (from == null || from.length != to.length) return to;
    final t = ((now - _arrived).inMicroseconds / _interval.inMicroseconds)
        .clamp(0.0, 1.0);
    return [
      for (var i = 0; i < to.length; i++) from[i] + (to[i] - from[i]) * t,
    ];
  }

  /// −72 dBFS 以下算静音，−10 dBFS 顶满。
  static double _level(double db) => ((db + 72) / 62).clamp(0.0, 1.0);

  @override
  Float32List get waveform => _empty;
  static final _empty = Float32List(0);

  @override
  double? get bpm => null;

  @override
  bool spectrum(Duration at, Float32List out) {
    if (_to == null) return false;
    final bands = _blend(_clock.elapsed);
    final n = bands.length;
    final span = math.log(_maxHz / 30);
    for (var i = 0; i < out.length; i++) {
      final hz = 20 * math.pow(1200, i / (out.length - 1));
      final at = math.log(hz / 30) / span * n - .5;
      if (at < -.5 || at > n - .5) {
        out[i] = 0;
        continue;
      }
      final a = at.floor().clamp(0, n - 1), b = (a + 1).clamp(0, n - 1);
      final f = (at - a).clamp(0.0, 1.0);
      out[i] = _level(bands[a] + (bands[b] - bands[a]) * f);
    }
    return true;
  }

  @override
  double bass(Duration at) {
    if (_to == null) return 0;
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
