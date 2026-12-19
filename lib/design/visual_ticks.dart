import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// 慢速装饰和进度指示按需申请帧。拖动直接更新，播放位置仍从播放器读取。
enum VisualRate {
  display(0),
  motion(1),
  calm(2),
  progress(3);

  const VisualRate(this.steps);
  final int steps;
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
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  int? _pending;
  VisualRate? _fastest;
  int generation = 0;

  void subscribe(VoidCallback listener, VisualRate rate) {
    if (!_rates.containsKey(listener)) addListener(listener);
    _rates[listener] = rate;
    _lifecycle ??= AppLifecycleListener(onStateChange: _sync);
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  void unsubscribe(VoidCallback listener) {
    if (_rates.remove(listener) == null) return;
    removeListener(listener);
    if (_rates.isEmpty) {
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
    if (_fastest == fastest) return;
    _fastest = fastest;
    _timer?.cancel();
    _timer = null;
    if (fastest == null) {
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
      _timer = Timer.periodic(
        Duration(milliseconds: 33 * fastest.steps),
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
    final interval = Duration(microseconds: 33333 * _rate!.steps);
    final last = _generation == _clock!.generation ? _last : null;
    final delta = last == null ? interval : now - last;
    // 对齐其他控件已请求的帧，留出约半个 60 Hz 帧的舍入余量。
    if (_rate != _clock!._fastest &&
        delta.inMicroseconds + 8333 < interval.inMicroseconds) {
      return;
    }
    _generation = _clock!.generation;
    _last = now;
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
