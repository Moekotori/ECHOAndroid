import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import 'lyric_line.dart';

/// 当前歌词行号，由播放时钟推算，只在换行时通知。
///
/// 歌词文字和背景共用同一个时钟：文字据此滚动，背景据此做换行反馈。
/// 只在歌词页可见时轮询（[active]），离屏时停表。
class LyricsClock extends ValueNotifier<int> {
  LyricsClock({
    required this.lines,
    required this.position,
    this.delay = Duration.zero,
  }) : super(0) {
    sync();
  }

  final List<LyricLine> lines;
  final activeRows = ValueNotifier<Set<int>>(const {});
  // 已经唱完的行不再逐帧读位置。复用换行采样，识别同一句内的回退。
  final sampledPosition = ValueNotifier(Duration.zero);
  late final _anchors = <int>[
    for (var i = 0; i < lines.length; i++)
      if (!lines[i].background) i,
  ];
  late final _ends = _lineEnds();
  late final _latestEnd = _latestEnds();
  late final _boundaries = _sampleBoundaries();

  List<int> _sampleBoundaries() {
    final times = <int>{};
    void addPauses(Duration start, List<LyricWord> words) {
      Duration? previous = start;
      for (final word in words) {
        // An implicit end coincides with the next start. Only genuine gaps
        // need to wake a sleeping sweep, never every adjacent syllable.
        if (previous != null && word.start > previous) {
          times.add(word.start.inMicroseconds);
        }
        previous = word.end;
      }
    }

    for (final line in lines) {
      times.add(line.at.inMicroseconds);
      addPauses(line.at, line.words);
      addPauses(line.at, line.romanizationWords);
    }
    for (final end in _ends) {
      if (end != null) times.add(end.inMicroseconds);
    }
    return times.toList()..sort();
  }

  /// 当前播放位置，读的是播放器按时间锚点推算的值，不触发通知。
  final Duration Function() position;

  /// 歌词延后量，用于蓝牙输出延迟补偿：声音晚于播放位置出来，歌词跟着晚。
  /// 只改显示时钟，不动歌词时间戳和跳转目标。
  Duration delay;

  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  /// 是否在走表。逐字高亮据此开关逐帧刷新，离屏时一起停。
  final running = ValueNotifier(false);

  bool get active => _timer != null;
  set active(bool on) {
    if (on == (_lifecycle != null) ||
        lines.isEmpty ||
        lines.first.at.isNegative) {
      return;
    }
    // 页面需要走表时才监听应用状态。系统停帧不会自动取消 Dart 定时器。
    if (on) {
      _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
      _onLifecycle(WidgetsBinding.instance.lifecycleState);
    } else {
      _lifecycle?.dispose();
      _lifecycle = null;
      _setRunning(false);
    }
  }

  void _onLifecycle(AppLifecycleState? state) =>
      _setRunning(state == null || state == AppLifecycleState.resumed);

  void _setRunning(bool on) {
    if (on == active) return;
    _timer?.cancel();
    _timer = null;
    running.value = on;
    if (!on) return;
    sync();
    // 只需发现换行，200 ms 足够，不必逐帧唤醒渲染。
    _schedule();
  }

  void _schedule() {
    final elapsed = now.inMicroseconds;
    final next = _firstAfter(
      _boundaries.length,
      (i) => _boundaries[i] <= elapsed,
    );
    final untilBoundary = next == _boundaries.length
        ? 200000
        : _boundaries[next] - elapsed;
    // The display clock can advance at up to 2×. Recheck just before a boundary.
    _timer = Timer(
      Duration(microseconds: (untilBoundary ~/ 2).clamp(8000, 200000)),
      () {
        sync();
        if (active) _schedule();
      },
    );
  }

  /// 扣掉延后量的歌词位置，逐字高亮逐帧读取。开头可能为负，此时停在第 0 行。
  Duration get now => position() - delay;

  /// 立即按当前位置校准，例如跳转之后。
  void sync() {
    final position = now;
    final playing = activeAt(position);
    if (!setEquals(activeRows.value, playing)) activeRows.value = playing;
    value = indexAt(position);
    sampledPosition.value = position;
  }

  /// 原始行尾优先，没有行尾时才用逐字结束时间或下一句。
  Duration? endOf(int i) => i >= 0 && i < _ends.length ? _ends[i] : null;

  /// 滚动锚点跟随主唱；和声的高亮由 [activeAt] 独立决定。
  int indexAt(Duration p) {
    if (_anchors.isEmpty) return math.max(0, startedAt(p));
    final until = _firstAfter(
      _anchors.length,
      (i) => lines[_anchors[i]].at <= p,
    );
    return _anchors[math.max(0, until - 1)];
  }

  int startedAt(Duration p) =>
      _firstAfter(lines.length, (i) => lines[i].at <= p) - 1;

  Set<int> activeAt(Duration p) {
    final last = startedAt(p);
    final from = _firstAfter(
      last + 1,
      (i) => _latestEnd[i] <= p.inMicroseconds,
    );
    return {
      for (var i = from; i <= last; i++)
        if (!lines[i].at.isNegative && (_ends[i] == null || p < _ends[i]!)) i,
    };
  }

  List<Duration?> _lineEnds() {
    final ends = List<Duration?>.filled(lines.length, null);
    Duration? nextLead;
    var end = lines.length;
    while (end > 0) {
      var start = end - 1;
      final at = lines[start].at;
      while (start > 0 && lines[start - 1].at == at) {
        start--;
      }
      for (var i = start; i < end; i++) {
        final line = lines[i];
        final wordEnd = line.words.lastOrNull?.end;
        if (line.end case final explicit? when explicit > at) {
          ends[i] = explicit;
        } else if (wordEnd != null &&
            wordEnd > at &&
            (line.background || nextLead == null || wordEnd > nextLead)) {
          ends[i] = wordEnd;
        } else {
          ends[i] = nextLead;
        }
      }
      if (lines.getRange(start, end).any((line) => !line.background) ||
          _anchors.isEmpty) {
        nextLead = at;
      }
      end = start;
    }
    return ends;
  }

  List<int> _latestEnds() {
    var latest = -1 << 52;
    return [
      for (final end in _ends)
        latest = math.max(latest, end?.inMicroseconds ?? (1 << 52)),
    ];
  }

  int _firstAfter(int length, bool Function(int) before) {
    var low = 0, high = length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (before(mid)) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _timer?.cancel();
    activeRows.dispose();
    sampledPosition.dispose();
    _timer = null;
    running.dispose();
    super.dispose();
  }
}
