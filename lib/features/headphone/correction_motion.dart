import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'correction_response.dart';

/// 校正曲线的动画状态：每个取样点各自用弹簧追目标，换预设、按住对比、
/// 关闭时曲线都是从当前形状流过去，中途再换也接得上。
///
/// 对照曲线（正在使用的那条）和明暗也在这里推进；同一个 Ticker，空闲时停表。
class CorrectionMotion extends ChangeNotifier {
  CorrectionMotion(TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  Duration _last = Duration.zero;

  final shown = List<double>.filled(correctionPoints, 0);
  final _vel = List<double>.filled(correctionPoints, 0);
  List<double> _target = flatCorrection;

  /// 对照曲线和它的显现程度。淡出时保留形状直到完全消失。
  List<double>? ghost;
  double ghostAlpha = 0;
  double _ghostV = 0;
  bool _ghostOn = false;

  /// 1 为点亮，0 为灰。
  double lit = 1;
  double _litV = 0;
  bool _litOn = true;

  /// 各段滤波器中心在横轴上的位置（0–1），曲线停稳时以小点标出。
  List<double> markers = const [];

  /// 曲线离目标多近：1 为停稳，0 为正在大幅变形。小点随之淡入淡出。
  double settle = 1;

  /// 手指扫看的横向位置（0–1）和读数指示的显现程度。
  double scrubX = 0;
  double scrub = 0;
  double _scrubV = 0;
  bool _scrubOn = false;

  /// 关闭动画时直接跳到终点。
  bool reduced = false;

  static const _k = 170.0, _c = 23.0;
  static const _fadeK = 140.0, _fadeC = 24.0;

  void setTarget(
    List<double> target, {
    List<double> markers = const [],
    bool immediate = false,
  }) {
    this.markers = markers;
    if (identical(target, _target)) return;
    _target = target;
    if (reduced || immediate) {
      shown.setAll(0, target);
      _vel.fillRange(0, correctionPoints, 0);
      settle = 1;
      notifyListeners();
      return;
    }
    // 先让小点隐去，免得新位置落在旧曲线上闪一下。
    settle = 0;
    _start();
  }

  /// 手指在图上的横向位置；松手传 null。
  void setScrub(double? fraction) {
    if (fraction != null) scrubX = fraction.clamp(0.0, 1.0);
    final on = fraction != null;
    if (on != _scrubOn) {
      _scrubOn = on;
      if (reduced) {
        scrub = on ? 1 : 0;
      } else {
        _start();
      }
    }
    notifyListeners();
  }

  void setGhost(List<double>? curve) {
    final on = curve != null;
    if (on) ghost = curve;
    if (on == _ghostOn) return;
    _ghostOn = on;
    if (reduced) {
      ghostAlpha = on ? 1 : 0;
      if (!on) ghost = null;
      notifyListeners();
      return;
    }
    _start();
  }

  void setLit(bool on) {
    if (on == _litOn) return;
    _litOn = on;
    if (reduced) {
      lit = on ? 1 : 0;
      notifyListeners();
      return;
    }
    _start();
  }

  void _start() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero
        ? 1 / 60
        : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 1 / 30);
    _last = now;
    var moving = false;
    var gap = 0.0;
    for (var i = 0; i < correctionPoints; i++) {
      final d = _target[i] - shown[i];
      if (d.abs() > gap) gap = d.abs();
      _vel[i] += (_k * d - _c * _vel[i]) * dt;
      shown[i] += _vel[i] * dt;
      if (d.abs() > .004 || _vel[i].abs() > .01) {
        moving = true;
      } else {
        shown[i] = _target[i];
        _vel[i] = 0;
      }
    }
    final (g, gv, ghostMoving) = _spring(
      ghostAlpha,
      _ghostV,
      _ghostOn ? 1 : 0,
      dt,
    );
    ghostAlpha = g;
    _ghostV = gv;
    if (!_ghostOn && ghostAlpha == 0) ghost = null;
    final (l, lv, litMoving) = _spring(lit, _litV, _litOn ? 1 : 0, dt);
    lit = l;
    _litV = lv;
    final (sc, scv, scrubMoving) = _spring(
      scrub,
      _scrubV,
      _scrubOn ? 1 : 0,
      dt,
    );
    scrub = sc;
    _scrubV = scv;
    final settled = (1 - gap / 1.2).clamp(0.0, 1.0);
    // 停稳的过程慢慢亮起，开始变形时立刻隐去。
    settle = settled < settle ? settled : settle + (settled - settle) * .18;
    moving = moving || ghostMoving || litMoving || scrubMoving || settle < .995;
    if (!moving) {
      settle = 1;
      _ticker.stop();
    }
    notifyListeners();
  }

  static (double, double, bool) _spring(
    double x,
    double v,
    double to,
    double dt,
  ) {
    v += (_fadeK * (to - x) - _fadeC * v) * dt;
    x += v * dt;
    if ((to - x).abs() < .002 && v.abs() < .01) return (to, 0, false);
    return (x, v, true);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
