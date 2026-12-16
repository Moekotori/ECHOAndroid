import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../settings/equalizer_presets.dart';
import 'eq_curve.dart';

/// 均衡器页共用的曲线动画状态：主图、预设缩略图和预设库顶部的曲线都画它。
///
/// 每段增益各自用弹簧追目标值；正在拖的那段直接跟手。拖动指示（竖线与圆点）、
/// 曲线明暗和 0 dB 吸附闪光也在这里推进，同一个 Ticker 驱动，空闲时停表。
class EqCurveMotion extends ChangeNotifier {
  EqCurveMotion(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  Duration _last = Duration.zero;

  final shown = List<double>.filled(eqBands.length, 0);
  final _vel = List<double>.filled(eqBands.length, 0);
  List<double> _target = List<double>.filled(eqBands.length, 0);

  /// 正在拖的频段；松手后为 null。
  int? get active => _active;
  int? _active;

  /// 拖动指示的出现程度（带一点回弹）和横向位置（0–1）。
  double indicator = 0, indicatorX = 0;
  double _indicatorV = 0;

  /// 1 为点亮，0 为灰（关闭、旁路或按住对比）。
  double lit = 1;
  double _litV = 0;
  bool _litTarget = true;

  /// 拖回 0 dB 时 0 线短暂加亮，从 1 衰减到 0。
  double flash = 0;

  /// 拖动开始前的曲线，拖动时淡淡留在原处作对照；指示收起后清掉。
  List<double>? ghost;

  /// 拖过 ±12 dB 时的橡皮筋余量，只作用于正在拖的那段，松手弹回。
  double _stretch = 0;

  /// 正在拖的那段的目标增益（不含橡皮筋）。
  double? get activeGain => _active == null ? null : _target[_active!];

  /// 关闭动画时直接跳到终点。
  bool reduced = false;

  static const _curveK = 210.0, _curveC = 24.0;
  static const _dotK = 420.0, _dotC = 26.0;
  static const _litK = 160.0, _litC = 26.0;

  void setTarget(List<double> gains) {
    var changed = false;
    for (var i = 0; i < gains.length; i++) {
      if (_target[i] != gains[i]) changed = true;
    }
    if (!changed) return;
    _target = List.of(gains);
    _kick();
  }

  void setLit(bool value) {
    if (_litTarget == value) return;
    _litTarget = value;
    _kick();
  }

  void setActive(int? band) {
    if (_active == band) return;
    _stretch = 0;
    if (band != null && indicator < .05) {
      indicatorX = eqBandFraction(band);
    }
    _active = band;
    _kick();
  }

  /// 第一次改动前记下原曲线。
  void captureGhost() {
    ghost ??= List.of(_target);
  }

  void stretch(double db) {
    if (_stretch == db) return;
    _stretch = db;
    _kick();
  }

  void pulseZero() {
    flash = 1;
    _kick();
  }

  /// 从平线升起，用于进页。
  void riseFromFlat() {
    for (var i = 0; i < shown.length; i++) {
      shown[i] = 0;
      _vel[i] = 0;
    }
    _kick();
  }

  void _kick() {
    if (reduced) {
      _snap();
      notifyListeners();
      return;
    }
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _snap() {
    for (var i = 0; i < shown.length; i++) {
      shown[i] = _target[i];
      _vel[i] = 0;
    }
    indicator = _active == null ? 0 : 1;
    if (_active case final a?) indicatorX = eqBandFraction(a);
    lit = _litTarget ? 1 : 0;
    flash = 0;
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : math.min(.032, (now - _last).inMicroseconds / 1e6);
    _last = now;
    var busy = false;

    for (var i = 0; i < shown.length; i++) {
      final t = i == _active ? _target[i] + _stretch : _target[i];
      if (i == _active) {
        // 跟手：几乎立即到位，只抹掉 0.5 dB 步进的顿挫。
        shown[i] += (t - shown[i]) * math.min(1, dt * 40);
        _vel[i] = 0;
      } else {
        final a = -_curveK * (shown[i] - t) - _curveC * _vel[i];
        _vel[i] += a * dt;
        shown[i] += _vel[i] * dt;
      }
      if ((shown[i] - t).abs() > .003 || _vel[i].abs() > .01) {
        busy = true;
      } else {
        shown[i] = t;
        _vel[i] = 0;
      }
    }

    final dotTarget = _active == null ? 0.0 : 1.0;
    final da = -_dotK * (indicator - dotTarget) - _dotC * _indicatorV;
    _indicatorV += da * dt;
    indicator += _indicatorV * dt;
    if ((indicator - dotTarget).abs() > .002 || _indicatorV.abs() > .01) {
      busy = true;
    } else {
      indicator = dotTarget;
      _indicatorV = 0;
    }

    if (_active case final a?) {
      final x = eqBandFraction(a);
      indicatorX += (x - indicatorX) * math.min(1, dt * 22);
      if ((indicatorX - x).abs() > .0005) busy = true;
    }

    final litTarget = _litTarget ? 1.0 : 0.0;
    final la = -_litK * (lit - litTarget) - _litC * _litV;
    _litV += la * dt;
    lit += _litV * dt;
    if ((lit - litTarget).abs() > .003 || _litV.abs() > .01) {
      busy = true;
    } else {
      lit = litTarget;
      _litV = 0;
    }

    if (_active == null && indicator.abs() < .002) ghost = null;

    if (flash > 0) {
      flash = math.max(0, flash - dt * 2.6);
      busy = true;
    }

    notifyListeners();
    if (!busy) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
