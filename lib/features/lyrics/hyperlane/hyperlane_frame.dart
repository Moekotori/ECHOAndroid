import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../catbot/catbot_signal.dart';

/// 对应 GPUI lyrics_view/stage_response.rs。每帧只采样一次，所有画布
/// 共用平滑后的读数。播放时间只用于取样，不能凭时间生成节拍。
class HyperlaneFrame extends ChangeNotifier {
  static const bands = 67;
  final levels = Float32List(bands);
  final peaks = Float32List(bands);
  final _raw = Float32List(bands);
  final _sky = ValueNotifier(0);
  final _lift = ValueNotifier(0.0);
  Listenable get sky => _sky;
  ValueListenable<double> get lift => _lift;
  double _skyElapsed = 0;
  bool _resting = true;
  bool get resting => _resting;
  double bass = 0, mid = 0, high = 0, pulse = 0, energy = 0;
  double phase = 0, travel = 0, time = 0;
  double _floor = 0, _lastLow = 0, _risingPeak = 0, _sinceHit = 1;

  double reach(int i, {bool peak = false}) {
    final value = (peak ? peaks : levels)[i];
    return value * (.94 + (.42 + .40 * i / (bands - 1)) * (1 - value));
  }

  void reset() {
    levels.fillRange(0, bands, 0);
    peaks.fillRange(0, bands, 0);
    bass = mid = high = pulse = energy = 0;
    phase = travel = time = 0;
    _floor = _lastLow = _risingPeak = 0;
    _sinceHit = 1;
    _skyElapsed = _lift.value = 0;
    _resting = true;
    _sky.value++;
    notifyListeners();
  }

  @override
  void dispose() {
    _sky.dispose();
    _lift.dispose();
    super.dispose();
  }

  void advance(
    CatbotSignal? signal,
    Duration position,
    double dt, {
    bool calm = false,
  }) {
    dt = dt.clamp(0, .08);
    if (dt <= 0) return;
    final strength = calm ? .32 : 1.0;
    final live = signal?.spectrum(position, _raw) ?? false;
    if (!live && _resting) return;
    final attack = 1 - math.exp(-dt * 34);
    final decay = 1 - math.exp(-dt * 9.5);
    double low = 0, bottom = 0, middle = 0, top = 0, topPeak = 0, peak = 0;
    var audible = false;
    for (var i = 0; i < bands; i++) {
      final sample = live && _raw[i].isFinite ? _raw[i].clamp(0.0, 1.0) : 0.0;
      final target = sample > .021 ? sample * math.sqrt(sample) : 0.0;
      if (target > 0) audible = true;
      final delta = target - levels[i];
      levels[i] += delta * (delta > 0 ? attack : decay);
      peaks[i] = math.max(levels[i], peaks[i] - dt * .77);
      peak = math.max(peak, peaks[i]);
      if (i < 14) {
        low += math.min(1, target * 1.12);
        bottom += levels[i];
      } else if (i < 43) {
        middle += levels[i];
      } else {
        top += levels[i];
        topPeak = math.max(topPeak, levels[i]);
      }
    }
    bass = bottom / 14;
    mid = middle / 29;
    high = top / (bands - 43) * .55 + topPeak * .45;
    energy = bass * .38 + mid * .41 + high * .21;
    final wasResting = _resting;
    _resting = !audible && energy <= .001 && peak <= .003;
    if (_resting && wasResting) return;

    time += dt * strength;
    _sinceHit += dt;
    if (audible) {
      low /= 14;
      pulse *= math.exp(-dt * 7.6);
      // 一次持续抬升的低频只触发一次，帧间插值不重复点亮。
      if (low < _risingPeak * .90) {
        _risingPeak = 0;
      } else if (_risingPeak > 0) {
        _risingPeak = math.max(low, _risingPeak);
      }
      final transient =
          math.max(0.0, low - _lastLow) * 2.1 + math.max(0.0, low - _floor);
      if (low > .045 &&
          _risingPeak == 0 &&
          transient > .074 &&
          low > _lastLow + .012 &&
          _sinceHit >= .128) {
        pulse = math.min(1, transient * 2.25) * strength;
        _risingPeak = low;
        _sinceHit = 0;
      }
      _lastLow = low;
      _floor += (low - _floor) * (1 - math.exp(-dt * 4));
      final step = dt * math.min(1, energy * 3.5) * strength;
      travel = (travel + step * (.065 + bass * .145 + pulse * .24)) % 1;
      phase += step * (1.1 + mid * 1.9 + high * .7);
    } else {
      pulse = _lastLow = _risingPeak = _floor = 0;
    }
    // 封面追随低频包络，避免低音入拍时在一帧内突然放大。
    final lift = _lift.value;
    final next = _resting
        ? 0.0
        : lift +
              (pulse - lift) * (1 - math.exp(-dt * (pulse > lift ? 28 : 12)));
    if (next < .003 || next < .012 && pulse < .003) {
      _lift.value = 0;
    } else if ((next - lift).abs() >= .002) {
      _lift.value = next;
    }
    // 慢速星轨和背景不必跟随频谱重绘，每秒最多约 30 次。
    _skyElapsed += dt;
    if (_skyElapsed >= 1 / 30 - .0005 || _resting || wasResting) {
      _skyElapsed = 0;
      _sky.value++;
    }
    notifyListeners();
  }
}
