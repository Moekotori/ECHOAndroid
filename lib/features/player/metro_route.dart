import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import '../library/track.dart';
import 'player_controller.dart';

/// 地铁线路页的一站：播放队列里的一首歌。
@immutable
class MetroStation {
  const MetroStation({
    required this.id,
    required this.title,
    required this.artist,
    this.duration = Duration.zero,
    this.index,
  });

  final String id, title, artist;
  final Duration duration;

  /// 在队列里的位置，换乘到这一站时用。随机播放的下一首没有固定位置，为空时走「下一首」。
  final int? index;
}

/// 播放方式就是线路的类型。
enum MetroLine {
  /// 顺序播放：开到最后一首为终点站。
  direct,

  /// 列表循环：环线，最后一站接回第一站。
  loop,

  /// 单曲循环：在本站折返。
  shuttle,

  /// 随机播放：只知道下一站。
  shuffle,

  /// 本地智能电台：已排好的站之后还会继续延长。
  extension;

  static MetroLine of(PlayMode mode) => switch (mode) {
    PlayMode.sequential => direct,
    PlayMode.loopAll => loop,
    PlayMode.loopOne => shuttle,
    PlayMode.shuffle => shuffle,
    PlayMode.smartRadio => extension,
  };
}

/// 当前这趟车：已过的站、本站、前方的站，以及线路类型。
@immutable
class MetroTrip {
  const MetroTrip({
    required this.line,
    required this.current,
    this.passed = const [],
    this.ahead = const [],
    this.number = 1,
    this.total = 1,
    this.terminus,
    this.loopBackTo,
  });

  final MetroLine line;
  final MetroStation current;

  /// 最近经过的站，越靠后离本站越近。
  final List<MetroStation> passed;

  /// 前方的站，第一项是下一站。
  final List<MetroStation> ahead;

  /// 本站在整条线路里的序号（从 1 起）和总站数，显示成站点编号。
  final int number, total;

  /// 顺序播放且前方站点没列全时，最后一站单独标出。
  final MetroStation? terminus;

  /// 环线列到头之后回到的那一站。
  final MetroStation? loopBackTo;

  MetroStation? get next => ahead.firstOrNull;
}

/// 跟随播放器维护 [MetroTrip]。本机播放只读取附近站点和需要显示的首末站。
/// 换乘（点站点）也从这里发出，本机播放带上快照版本，队列已变时由原生层拒绝。
class MetroRouteSource extends ChangeNotifier {
  MetroRouteSource(this.player) {
    player.addListener(_sync);
    _sync();
  }

  final PlayerController player;

  /// 前方最多列出的站数，多出的并成终点站或环线回程。
  static const maxAhead = 8;

  MetroTrip? _trip;
  MetroTrip? get trip => _trip;

  LocalQueuePage? _near, _edge;
  int _request = 0;
  Object? _key;

  void _sync() {
    final track = player.track;
    if (track == null) return;
    final native = player.isNative;
    final state = player.nativeState;
    final key = (
      track.id,
      native ? state.queueIndex : player.sampleQueueIndex,
      player.playMode,
      native ? state.queueRevision : player.sampleQueue.length,
      next: native && state.shuffle ? state.shuffledNext : null,
      nextIndex: native && state.shuffle ? state.shuffledNextIndex : null,
    );
    if (key == _key) return;
    _key = key;
    _request++;
    if (native && !_ready) unawaited(_load());
    _rebuild();
  }

  bool _covers(LocalQueuePage page, int index, MetroLine line) {
    final ahead = line == MetroLine.shuttle || line == MetroLine.shuffle
        ? 0
        : maxAhead;
    return index >= 0 &&
        index < page.total &&
        page[math.max(0, index - 2)] != null &&
        page[math.min(page.total - 1, index + ahead)] != null;
  }

  int? _endpoint(LocalQueuePage near, MetroLine line) => switch (line) {
    MetroLine.loop when near.offset > 0 => 0,
    MetroLine.direct when near[near.total - 1] == null => near.total - 1,
    _ => null,
  };

  bool get _ready {
    final state = player.nativeState;
    final line = MetroLine.of(player.playMode);
    final near = _near;
    if (near == null ||
        near.revision != state.queueRevision ||
        !_covers(near, state.queueIndex ?? -1, line)) {
      return false;
    }
    final end = _endpoint(near, line);
    return end == null ||
        (_edge?.revision == near.revision && _edge?.offset == end);
  }

  Future<void> _load() async {
    final request = ++_request;
    final state = player.nativeState;
    final index = state.queueIndex;
    if (index == null || index < 0 || player.isRadio || player.isPodcast) {
      return;
    }
    final line = MetroLine.of(player.playMode);
    final revision = state.queueRevision;
    const queue = LocalPlaybackQueue();
    try {
      var near = _near;
      if (near == null ||
          near.revision != revision ||
          !_covers(near, index, line)) {
        near = await queue.window(
          offset: math.max(0, index - 8),
          limit: 32,
          revision: revision,
        );
      }
      if (request != _request || !_covers(near, index, line)) return;
      final end = _endpoint(near, line);
      if (end != null &&
          (_edge?.revision != revision || _edge?.offset != end)) {
        final edge = await queue.window(
          offset: end,
          limit: end == 0 ? maxAhead : 1,
          revision: revision,
        );
        if (request != _request || edge.total != near.total) return;
        _edge = edge;
      }
      _near = near;
      _rebuild();
    } on Exception {
      // 读不到队列时仍显示本站和下一站。
    }
  }

  void _rebuild() {
    final track = player.track;
    if (track == null) return;
    final line = MetroLine.of(player.playMode);
    final current = _station(
      track,
      player.isNative ? player.nativeState.queueIndex : player.sampleQueueIndex,
    );
    final total = player.isNative
        ? (_ready ? _near!.total : 0)
        : player.sampleQueue.length;
    final index = player.isNative
        ? player.nativeState.queueIndex ?? -1
        : player.sampleQueueIndex;
    _trip = _plan(line, current, total, index);
    notifyListeners();
  }

  LocalQueueTrack? _trackAt(int index) {
    final edge = _edge;
    return _near?[index] ??
        (edge != null && edge.revision == _near?.revision ? edge[index] : null);
  }

  // Only materialize the stations on screen, even for a large appended playlist.
  MetroStation _stationAt(int index) {
    if (!player.isNative) return _station(player.sampleQueue[index], index);
    final t = _trackAt(index)!;
    return MetroStation(
      id: t.id,
      title: t.title,
      artist: t.artist,
      duration: t.duration,
      index: index,
    );
  }

  static MetroStation _station(Track t, int? index) => MetroStation(
    id: t.id,
    title: t.title,
    artist: t.artist,
    duration: t.duration,
    index: index,
  );

  MetroTrip _plan(MetroLine line, MetroStation current, int total, int index) {
    final here = index >= 0 && index < total ? _stationAt(index) : null;
    if (here == null ||
        here.id != current.id ||
        player.isRadio ||
        player.isPodcast) {
      final next = line == MetroLine.shuffle ? player.shuffledNext : null;
      return MetroTrip(
        line: line,
        current: current,
        ahead: [if (next != null) _station(next, null)],
      );
    }
    final passed = [
      if (index >= 2) _stationAt(index - 2),
      if (index >= 1) _stationAt(index - 1),
    ];
    switch (line) {
      case MetroLine.shuttle:
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: [here],
          number: index + 1,
          total: total,
        );
      case MetroLine.shuffle:
        final next = player.shuffledNext;
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: [if (next != null) _station(next, null)],
          number: index + 1,
          total: total,
        );
      case MetroLine.loop:
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: [
            for (var i = 1; i <= maxAhead && i < total; i++)
              _stationAt((index + i) % total),
          ],
          number: index + 1,
          total: total,
          loopBackTo: total > 1 ? _stationAt(0) : null,
        );
      case MetroLine.direct || MetroLine.extension:
        final shown = [
          for (var i = index + 1; i < total && i <= index + maxAhead; i++)
            _stationAt(i),
        ];
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: shown,
          number: index + 1,
          total: total,
          terminus: line == MetroLine.direct && index + 1 + shown.length < total
              ? _stationAt(total - 1)
              : null,
        );
    }
  }

  /// 换乘到某一站：样例播放直接从那首开始；本机播放按快照版本跳过去。
  /// 队列已在别处改动时返回 false，由页面提示。
  Future<bool> transfer(MetroStation station) async {
    final index = station.index;
    if (index == null) {
      player.next();
      return true;
    }
    if (!player.isNative) {
      final queue = player.sampleQueue;
      if (index < 0 || index >= queue.length) return false;
      player.play(queue[index], queue: queue, startIndex: index);
      return true;
    }
    final near = _near;
    if (near == null ||
        near.revision != player.nativeState.queueRevision ||
        index < 0 ||
        _trackAt(index)?.id != station.id) {
      return false;
    }
    try {
      await const LocalPlaybackQueue().edit(
        LocalQueueAction.play,
        near.revision,
        index: index,
      );
      return true;
    } on Exception {
      unawaited(_load());
      return false;
    }
  }

  @override
  void dispose() {
    _request++;
    player.removeListener(_sync);
    super.dispose();
  }
}
