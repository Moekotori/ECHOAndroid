import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';

import 'device_track.dart';
import 'track.dart';

/// 只用于按绝对偏移查询的本机歌曲。跳过的区间保留滚动高度，不创建曲目对象。
/// 歌单有重复成员和独立页码，仍由歌单列表管理。
class DeviceSongWindow {
  static const pageSize = 50;
  static const maxRequest = 200;
  static const _maxWindows = 6;

  final _pages = <int, List<Track>>{};
  final _rows = <int, Track>{};
  final _indices = <String, int>{};
  int _end = 0;
  int get end => _end;
  bool get hasGaps => _rows.length < end;

  void clear() {
    _pages.clear();
    _rows.clear();
    _indices.clear();
    _end = 0;
  }

  int indexOf(Track track) => _indices[track.id] ?? -1;

  Track? operator [](int index) => _rows[index];

  /// 顺着已读区间向下滚时不重复取前一页。跨段跳转则留一页历史供点播。
  int windowStart(int index) =>
      this[index - 1] != null ? index : math.max(0, index - pageSize);

  /// 回滚补页时，后到的窗口优先覆盖旧数据。
  void put(int offset, LocalTrackPage page) {
    final rows = page.tracks.map(displayDeviceTrack).toList(growable: false);
    final limit = offset + rows.length;
    _end = math.min(page.totalCount, math.max(_end, limit));
    _pages.removeWhere(
      (start, old) =>
          start >= end || (start >= offset && start + old.length <= limit),
    );
    if (rows.isNotEmpty) {
      _pages.remove(offset);
      _pages[offset] = rows;
    }
    while (_pages.length > _maxWindows) {
      _pages.remove(_pages.keys.first);
    }
    _rows.clear();
    for (final entry in _pages.entries) {
      for (var i = 0; i < entry.value.length && entry.key + i < end; i++) {
        _rows[entry.key + i] = entry.value[i];
      }
    }
    _indices.clear();
    _rows.forEach((i, track) => _indices[track.id] = i);
  }

  /// 队列只能使用连续的已加载区间，续播游标始终指向全局下一首。
  ({List<Track> tracks, int selected, int cursor}) queueAt(int index) {
    var start = index;
    final history = end <= maxRequest ? end : pageSize;
    while (index - start < history && this[start - 1] != null) {
      start--;
    }
    final tracks = <Track>[];
    while (tracks.length < maxRequest) {
      final row = this[start + tracks.length];
      if (row == null) break;
      tracks.add(row);
    }
    return (
      tracks: tracks,
      selected: index - start,
      cursor: start + tracks.length,
    );
  }
}
