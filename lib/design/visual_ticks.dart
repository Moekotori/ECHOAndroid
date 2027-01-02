import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// 慢速装饰和进度指示按需申请帧。拖动直接更新，播放位置仍从播放器读取。
enum VisualRate {
  display(0),
  motion(1),
  calm(2),
  progress(3),
  seconds(30);

  const VisualRate(this.steps);
  final int steps;
  int get _timerMs => this == seconds ? 1000 : 33 * steps;
  static VisualRate animation(BuildContext context) =>
      MotionPreference.calmOf(context) ? calm : motion;

  // 按实际播完一首的秒数估算进度条移动速度。短片段仍跟随屏幕刷新。
  static VisualRate forTrack(Duration duration, double speed) {
    final seconds = duration.inMilliseconds / 1000 / speed;
    if (seconds < 20) return display;
    if (seconds < 60) return motion;
    if (seconds < 120) return calm;
    return progress;
  }
}

/// 每个 Flutter 视图只在有可见订阅时运行一个定时器。每次只预约一个 vsync，
/// 主线程忙时跳过错过的帧，不补画。视图之间不共享订阅或动画状态。
class _VisualClock extends ChangeNotifier {
  static final _views = Expando<_VisualClock>();
  static _VisualClock of(BuildContext context) =>
      _views[View.of(context)] ??= _VisualClock();

  final _rates = <VoidCallback, VisualRate>{};
  final _smooth60 = <VoidCallback>{};
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  int? _pending;
  VisualRate? _fastest;
  bool _running60 = false;
  int generation = 0;

  bool get _hasAny => _rates.isNotEmpty || _smooth60.isNotEmpty;

  void subscribe(VoidCallback listener, VisualRate rate) {
    if (!_rates.containsKey(listener)) addListener(listener);
    _rates[listener] = rate;
    _lifecycle ??= AppLifecycleListener(onStateChange: _sync);
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void unsubscribe(VoidCallback listener) {
    if (_rates.remove(listener) == null) return;
    removeListener(listener);
    if (!_hasAny) {
      _lifecycle?.dispose();
      _lifecycle = null;
    }
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void subscribe60(VoidCallback listener) {
    if (_smooth60.add(listener)) addListener(listener);
    _lifecycle ??= AppLifecycleListener(onStateChange: _sync);
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void unsubscribe60(VoidCallback listener) {
    if (!_smooth60.remove(listener)) return;
    removeListener(listener);
    if (!_hasAny) {
      _lifecycle?.dispose();
      _lifecycle = null;
    }
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void _sync(AppLifecycleState? state) {
    final awake = state == null || state == AppLifecycleState.resumed;
    final fastest = !awake || _rates.isEmpty
        ? null
        : _rates.values.reduce((a, b) => a.steps < b.steps ? a : b);
    final want60 = awake && _smooth60.isNotEmpty && fastest != VisualRate.display;
    if (_fastest == fastest && _running60 == want60) return;
    final starting60 = want60 && !_running60;
    _fastest = fastest;
    _running60 = want60;
    _timer?.cancel();
    _timer = null;
    if (fastest == null && !want60) {
      if (_pending case final id?) {
        SchedulerBinding.instance.cancelFrameCallbackWithId(id);
        _pending = null;
      }
      generation++;
      return;
    }
    if (fastest == VisualRate.display) {
      _request();
    } else {
      if (starting60) _request();
      final ms = want60 ? 16 : fastest!._timerMs;
      _timer = Timer.periodic(
        Duration(milliseconds: ms),
        (_) => _request(),
      );
    }
  }

  void _request() {
    _pending ??= SchedulerBinding.instance.scheduleFrameCallback(_deliver);
  }

  void _deliver(Duration time) {
    _pending = null;
    notifyListeners();
    if (_fastest == VisualRate.display) _request();
  }
}

/// [visualRate] 为 null 时完全停表，离屏或退到后台时自动挂起。
mixin VisualTicks<T extends StatefulWidget> on State<T> {
  _VisualClock? _clock;
  VisualRate? _rate;
  Duration? _last;
  int _dueUs = 0;
  int? _generation;

  set visualRate(VisualRate? next) {
    if (_rate == next) return;
    _rate = next;
    _syncVisuals();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TickerMode.valuesOf(context).enabled
        ? _VisualClock.of(context)
        : null;
    if (_clock == next) return;
    _clock?.unsubscribe(_tickVisual);
    _clock = next;
    _syncVisuals();
  }

  void _syncVisuals() {
    _last = null;
    if (_rate case final rate?) {
      _clock?.subscribe(_tickVisual, rate);
    } else {
      _clock?.unsubscribe(_tickVisual);
    }
  }

  void _tickVisual() {
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final clock = _clock!;
    final last = _generation == clock.generation ? _last : null;
    final rate = _rate!;
    final vsync = clock._fastest == VisualRate.display;
    final period = vsync ? 33333 * rate.steps : rate._timerMs * 1000;
    if (period > 0) {
      // 用目标时间累加，不能以实际送达时刻重置周期。15 Hz 和 10 Hz 共用
      // 时钟时需要交替间隔一、两拍；高刷下也不能每次都提前半个 60 Hz 帧。
      final us = now.inMicroseconds;
      final slack = vsync || clock._running60 ? 2000 : 8333;
      if (last == null ||
          (!clock._running60 && rate == clock._fastest) ||
          us >= _dueUs + period) {
        _dueUs = us + period;
      } else {
        if (us + slack < _dueUs) return;
        _dueUs += period;
      }
    }
    _generation = clock.generation;
    _last = now;
    final delta = last == null
        ? Duration(microseconds: 33333 * rate.steps)
        : now - last;
    onVisualTick(
      delta > const Duration(milliseconds: 100)
          ? const Duration(milliseconds: 100)
          : delta,
    );
  }

  void onVisualTick(Duration delta);

  @override
  void dispose() {
    _clock?.unsubscribe(_tickVisual);
    super.dispose();
  }
}

/// 呼吸灯、扩散圈等循环装饰只通知画布，共用视图时钟。
/// 关闭动效或隐藏后停止，重新露出时从原相位继续。
mixin VisualLoop<T extends StatefulWidget> on State<T>, VisualTicks<T> {
  final phase = ValueNotifier(0.0);
  Duration get cycle;
  bool get looping => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncLoop();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncLoop();
  }

  void _syncLoop() {
    visualRate = looping && !Motion.reduced(context)
        ? VisualRate.animation(context)
        : null;
  }

  @override
  void onVisualTick(Duration delta) {
    phase.value =
        (phase.value + delta.inMicroseconds / cycle.inMicroseconds) % 1;
  }

  @override
  void dispose() {
    phase.dispose();
    super.dispose();
  }
}

/// 60 Hz 顺滑动画（如逐字歌词扫光）：与同一视图的 [_VisualClock] 共用定时器，
/// 在 120 Hz 屏幕上避免空帧唤醒，且与 30 Hz/10 Hz 背景动画同帧合成。
mixin VisualSmoothTicks<T extends StatefulWidget> on State<T> {
  _VisualClock? _smoothClock;
  bool _smoothActive = false;
  int _lastSmoothUs = 0;

  bool get smoothTickActive => _smoothActive;

  set smoothTickActive(bool next) {
    if (_smoothActive == next) return;
    _smoothActive = next;
    _syncSmooth();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TickerMode.valuesOf(context).enabled
        ? _VisualClock.of(context)
        : null;
    if (_smoothClock == next) return;
    _smoothClock?.unsubscribe60(_onSmoothClock);
    _smoothClock = next;
    _syncSmooth();
  }

  void _syncSmooth() {
    _lastSmoothUs = 0;
    if (_smoothActive) {
      _smoothClock?.subscribe60(_onSmoothClock);
    } else {
      _smoothClock?.unsubscribe60(_onSmoothClock);
    }
  }

  void _onSmoothClock() {
    final nowUs = SchedulerBinding.instance.currentFrameTimeStamp.inMicroseconds;
    if (_lastSmoothUs != 0 && nowUs - _lastSmoothUs < 14000) return;
    _lastSmoothUs = nowUs;
    onSmoothTick();
  }

  void onSmoothTick();

  @override
  void dispose() {
    _smoothClock?.unsubscribe60(_onSmoothClock);
    super.dispose();
  }
}
