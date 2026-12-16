import 'dart:math' as math;
import 'dart:typed_data';

import '../features/lyrics/catbot/catbot_signal.dart';

/// 样例频谱与波形：按样例歌词的段落起伏（前奏轻、副歌重），96 BPM 的底鼓与镲片。
/// 只为看舞台的动静，数值不对应任何真实音频。
class SampleCatbotSignal extends CatbotSignal {
  SampleCatbotSignal({required this.duration, this.seed = 7})
    : waveform = _waveform(duration, seed);

  final Duration duration;
  final int seed;

  @override
  final Float32List waveform;

  @override
  double? get bpm => 96;

  static double _section(double t) {
    // 前奏 0–18、主歌、副歌 88–122、间奏、二段主歌、副歌 176–212、尾声。
    if (t < 18) return .32 + t / 18 * .18;
    if (t < 88) return .58;
    if (t < 122) return .9;
    if (t < 140) return .42;
    if (t < 176) return .62;
    if (t < 212) return .94;
    if (t < 256) return .6;
    return math.max(.12, .6 - (t - 256) / 20);
  }

  static Float32List _waveform(Duration d, int seed) {
    const n = 420;
    final out = Float32List(n);
    final rng = math.Random(seed);
    final secs = d.inMilliseconds / 1000;
    for (var i = 0; i < n; i++) {
      final t = i / n * secs;
      // 慢起伏加一点随机，再按拍子给出重音，轮廓像一首歌而不是噪声。
      final swell = .62 + .22 * math.sin(i * .37) * math.sin(i * .13 + 1);
      final accent = i % 4 == 0 ? .12 : 0;
      final v = _section(t) * (swell + accent + rng.nextDouble() * .16);
      out[i] = v.clamp(0, 1).toDouble();
    }
    return out;
  }

  @override
  bool spectrum(Duration at, Float32List out) {
    final t = at.inMicroseconds / 1e6;
    final env = _section(t);
    final beats = t * 96 / 60;
    final kick = math.exp(-(beats % 1) * 7);
    final snare = (beats % 2) >= 1 ? math.exp(-((beats % 2) - 1) * 9) : 0.0;
    final hat = math.exp(-((beats * 2) % 1) * 12);
    final n = out.length;
    for (var i = 0; i < n; i++) {
      final f = i / (n - 1);
      // 高频按斜率滚降，低音区有一串缓慢漂移的谐波峰，人声共振峰在中段左右摆动。
      final tilt = .82 * math.pow(1 - f, 1.35) + .06;
      final harmonics =
          math.pow(math.max(0, math.sin(f * math.pi * 9 + t * .7)), 6) *
          .26 *
          (1 - f);
      final voice =
          math.exp(-math.pow((f - .5 - .06 * math.sin(t * .9)) / .075, 2)) *
          .34;
      final low = f < .22 ? kick * (1 - f / .22) * .5 : 0;
      final mid = math.exp(-math.pow((f - .42) / .1, 2)) * snare * .32;
      final high = f > .68 ? hat * (f - .68) * 1.3 : 0;
      final flutter =
          (math.sin(t * 4.1 + i * 1.7) * .5 + .5) *
          (math.sin(t * 2.3 + i * .61 + seed) * .5 + .5) *
          .24;
      final v =
          (tilt * .78 + harmonics + voice + low + mid + high + flutter) * env -
          .04;
      out[i] = (v * 1.12).clamp(0, 1).toDouble();
    }
    return true;
  }

  @override
  double bass(Duration at) {
    final t = at.inMicroseconds / 1e6;
    final beat = (t * 96 / 60) % 1;
    return (math.exp(-beat * 6) * _section(t)).clamp(0, 1).toDouble();
  }
}
