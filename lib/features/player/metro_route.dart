import 'dart:async';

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

/// 跟随播放器维护 [MetroTrip]：样例播放直接读样例队列；本机播放在队列版本变化时读一次快照。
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

  LocalQueueSnapshot? _snapshot;
  int? _loadedRevision;
  int _request = 0;
  (String?, int?, PlayMode, int)? _key;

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
    );
    if (key == _key) return;
    _key = key;
    if (native && state.queueRevision != _loadedRevision) {
      unawaited(_load(state.queueRevision));
    }
    _rebuild();
  }

  Future<void> _load(int revision) async {
    final request = ++_request;
    try {
      final snapshot = await const LocalPlaybackQueue().snapshot();
      if (request != _request) return;
      _snapshot = snapshot;
      _loadedRevision = revision;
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
    final queue = player.isNative ? _nativeQueue() : _sampleQueue();
    final index = player.isNative
        ? player.nativeState.queueIndex ?? -1
        : player.sampleQueueIndex;
    _trip = _plan(line, current, queue, index);
    notifyListeners();
  }

  List<MetroStation> _sampleQueue() => [
    for (final (i, t) in player.sampleQueue.indexed) _station(t, i),
  ];

  List<MetroStation> _nativeQueue() {
    final snapshot = _snapshot;
    if (snapshot == null) return const [];
    return [
      for (final (i, t) in snapshot.tracks.indexed)
        MetroStation(
          id: t.id,
          title: t.title,
          artist: t.artist,
          duration: t.duration,
          index: i,
        ),
    ];
  }

  static MetroStation _station(Track t, int? index) => MetroStation(
    id: t.id,
    title: t.title,
    artist: t.artist,
    duration: t.duration,
    index: index,
  );

  MetroTrip _plan(
    MetroLine line,
    MetroStation current,
    List<MetroStation> queue,
    int index,
  ) {
    final known =
        index >= 0 && index < queue.length && queue[index].id == current.id;
    if (!known || player.isRadio || player.isPodcast) {
      final next = line == MetroLine.shuffle ? player.shuffledNext : null;
      return MetroTrip(
        line: line,
        current: current,
        ahead: [if (next != null) _station(next, null)],
      );
    }
    final here = queue[index];
    final passed = queue
        .sublist(0, index)
        .reversed
        .take(2)
        .toList()
        .reversed
        .toList();
    switch (line) {
      case MetroLine.shuttle:
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: [here],
          number: index + 1,
          total: queue.length,
        );
      case MetroLine.shuffle:
        final next = player.shuffledNext;
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: [if (next != null) _station(next, null)],
          number: index + 1,
          total: queue.length,
        );
      case MetroLine.loop:
        final rest = [...queue.skip(index + 1), ...queue.take(index)];
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: rest.take(maxAhead).toList(),
          number: index + 1,
          total: queue.length,
          loopBackTo: queue.length > 1 ? queue.first : null,
        );
      case MetroLine.direct || MetroLine.extension:
        final rest = queue.skip(index + 1).toList();
        final shown = rest.take(maxAhead).toList();
        return MetroTrip(
          line: line,
          current: here,
          passed: passed,
          ahead: shown,
          number: index + 1,
          total: queue.length,
          terminus: line == MetroLine.direct && rest.length > shown.length
              ? rest.last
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
    final snapshot = _snapshot;
    if (snapshot == null) return false;
    try {
      await const LocalPlaybackQueue().edit(
        LocalQueueAction.play,
        snapshot.revision,
        index: index,
      );
      return true;
    } on Exception {
      unawaited(_load(player.nativeState.queueRevision));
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
