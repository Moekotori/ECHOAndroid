import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 仅在显式开启的 profile 构建中接收引擎已渲染的帧，不主动请求帧。
/// 每 120 帧输出一次，切换刷新率时重新分组。只记录耗时，不读取曲目信息。
void startFrameProfile() {
  final binding = SchedulerBinding.instance;
  final window = FrameProfileWindow(debugPrint);
  binding.addTimingsCallback((frames) {
    final hz = binding.platformDispatcher.implicitView?.display.refreshRate;
    if (hz != null) window.add(frames, hz);
  });
}

class FrameProfileWindow {
  FrameProfileWindow(this.report);

  final ValueChanged<String> report;
  static const _size = 120;
  final _ui = <int>[];
  final _raster = <int>[];
  double _hz = 0;
  int _over = 0;

  void add(List<FrameTiming> frames, double hz) {
    if (!hz.isFinite || hz <= 0) return;
    if (hz != _hz) {
      _reset();
      _hz = hz;
    }
    final budget = Duration.microsecondsPerSecond / hz;
    for (final frame in frames) {
      final ui = frame.buildDuration.inMicroseconds;
      final raster = frame.rasterDuration.inMicroseconds;
      _ui.add(ui);
      _raster.add(raster);
      // UI 和 raster 流水执行，分别比较预算，同一帧只计一次。
      if (ui > budget || raster > budget) _over++;
      if (_ui.length == _size) {
        report(
          '[ECHO frames] ${hz.toStringAsFixed(1)} Hz '
          'budget ${_ms(budget)} ms, over $_over/$_size, '
          'UI ${_stats(_ui)}, raster ${_stats(_raster)}',
        );
        _reset();
      }
    }
  }

  static String _ms(num us) => (us / 1000).toStringAsFixed(2);

  static String _stats(List<int> times) {
    times.sort();
    return 'p95 ${_ms(times[(_size * .95).ceil() - 1])} ms '
        'max ${_ms(times.last)} ms';
  }

  void _reset() {
    _ui.clear();
    _raster.clear();
    _over = 0;
  }
}
