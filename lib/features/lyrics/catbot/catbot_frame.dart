import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../player/seek_scrub.dart';
import 'catbot_signal.dart';

/// 舞台每帧共用的读数：播放位置、圆环转角、频谱柱与峰值。
///
/// 页面的动效时钟调用 [advance]，画圆环、频谱、波形和读数的部件只监听它，
/// 不重建整页。
class CatbotFrame extends ChangeNotifier {
  CatbotFrame(this.signal);

  CatbotSignal signal;

  /// 横向频谱的柱数，按对数频率 20 Hz–24 kHz 等分。
  static const barCount = 56;

  /// 圆环左右镜像的频段数，取 30 Hz–16 kHz，与 PC 相同。
  static const orbitBands = 56;

  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;

  /// 当前曲目的标识；拖动途中它或 [duration] 变了，这次拖动作废。
  Object? track;

  late final _scrub = SeekScrub(
    identity: () => (track, duration),
    onVoid: notifyListeners,
  );

  /// 拖动波形时的预览位置，松手才跳转。
  Duration? get scrub => switch (_scrub.fraction) {
    final f? => duration * f,
    null => null,
  };

  void pressScrub() => _scrub.press();

  void cancelPreview() => _scrub.cancelPreview();

  void beginScrub(double fraction) {
    if (duration <= Duration.zero || !_scrub.check()) return;
    _scrub.start(fraction);
    notifyListeners();
  }

  void moveScrub(double fraction) {
    if (_scrub.move(fraction)) notifyListeners();
  }

  /// 松手：返回要跳转的位置；途中切歌或时长变化时返回 null。
  Duration? endScrub() {
    final had = _scrub.active;
    final fraction = _scrub.end();
    if (had) notifyListeners();
    return fraction == null ? null : duration * fraction;
  }

  void cancelScrub() {
    if (_scrub.cancel()) notifyListeners();
  }

  /// 峰值始终在柱高之上，峰值和低频脉冲消退后就能停表。
  bool get settling => bass > .001 || peaks.any((height) => height > 0);

  /// 圆环转动用的秒数，暂停后随频谱一起停下。
  double rotation = 0;

  /// 平滑后的柱高 0–1：上冲快、回落慢，暂停时缓缓落到底。
  final bars = Float32List(barCount);

  /// 峰值帽：顶到最高处停一下，再像受重力一样加速落下。
  final peaks = Float32List(barCount);
  final orbit = Float32List(orbitBands);
  double bass = 0;
  final _raw = Float32List(barCount);
  final _hold = Float32List(barCount);
  final _fall = Float32List(barCount);
  double? _last;

  Duration get shown => scrub ?? position;

  double get progress => duration.inMicroseconds <= 0
      ? 0
      : (shown.inMicroseconds / duration.inMicroseconds).clamp(0, 1).toDouble();

  /// [elapsed] 是动画累计秒数，暂停时柱子照常回落。
  void advance({
    required Duration position,
    required Duration duration,
    required bool playing,
    required double rotation,
    required double elapsed,
  }) {
    this.position = position;
    this.duration = duration;
    _scrub.check();
    this.playing = playing;
    this.rotation = rotation;
    final dt = _last == null ? 0.0 : (elapsed - _last!).clamp(0, .1).toDouble();
    _last = elapsed;
    final live = playing && scrub == null && signal.spectrum(position, _raw);
    if (!live) _raw.fillRange(0, barCount, 0);
    final attack = 1 - math.exp(-dt * 32);
    const release = 1.5, hold = .38, gravity = 2.6;
    for (var i = 0; i < barCount; i++) {
      final target = _raw[i] * .95;
      final h = bars[i];
      bars[i] = target > h
          ? h + (target - h) * attack
          : math.max(target, h - release * dt);
      if (bars[i] >= peaks[i]) {
        peaks[i] = bars[i];
        _hold[i] = hold;
        _fall[i] = 0;
      } else if (_hold[i] > 0) {
        _hold[i] -= dt;
      } else {
        _fall[i] += gravity * dt;
        peaks[i] = math.max(bars[i], peaks[i] - _fall[i] * dt);
      }
    }
    final lo = math.log(30 / 20) / math.log(1200);
    final hi = math.log(16000 / 20) / math.log(1200);
    for (var i = 0; i < orbitBands; i++) {
      final f = (lo + (hi - lo) * i / (orbitBands - 1)) * (barCount - 1);
      final a = f.floor(), b = math.min(a + 1, barCount - 1);
      final v = bars[a] + (bars[b] - bars[a]) * (f - a);
      orbit[i] = ((v - .12) / .66).clamp(0, 1).toDouble();
    }
    final target = live ? signal.bass(position) : 0.0;
    bass += (target - bass) * (target > bass ? attack : 1 - math.exp(-dt * 6));
    notifyListeners();
  }

  /// 节拍游标的位置 0–1，两拍一个来回。
  double beat() {
    final bpm = signal.bpm;
    if (bpm == null) return 0;
    final beats = shown.inMicroseconds / 1e6 * bpm / 60;
    return 1 - ((beats % 2) - 1).abs();
  }
}
