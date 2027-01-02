import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';

/// A short, revision-bound cache of physical queue positions. IDs can repeat.
/// Callers own the lifetime of the cache and serialize reads for their view.
class QueueWindow {
  QueueWindow(LocalQueuePage first)
    : revision = first.revision,
      total = first.total,
      nextUpIndices = first.nextUpIndices,
      _pages = [first];

  /// On leaving search, keep just the visible portion. Copy the slice so the
  /// backing storage for the full result can be reclaimed.
  factory QueueWindow.fromSnapshot(
    LocalQueueSnapshot snapshot,
    int focus,
    List<int> nextUpIndices,
  ) {
    final total = snapshot.tracks.length;
    final start = math.max(
      0,
      math.min(focus - _pageSize ~/ 4, total - _pageSize),
    );
    return QueueWindow(
      LocalQueuePage(
        revision: snapshot.revision,
        total: total,
        offset: start,
        tracks: snapshot.tracks.sublist(
          start,
          math.min(total, start + _pageSize),
        ),
        nextUpIndices: nextUpIndices,
      ),
    );
  }

  static bool needsPaging(int count) => count > _pageSize;

  static const _queue = LocalPlaybackQueue();
  static const _pageSize = 128;
  static const _capacity = 4;
  final int revision, total;
  final List<int> nextUpIndices;
  final List<LocalQueuePage> _pages;

  static Future<LocalQueuePage> firstPage(
    int index, {
    int? revision,
    bool includeNextUp = false,
  }) => _queue.window(
    offset: math.max(0, index - _pageSize ~/ 4),
    limit: _pageSize,
    revision: revision,
    includeNextUp: includeNextUp,
  );

  LocalQueueTrack? operator [](int index) {
    for (var i = 0; i < _pages.length; i++) {
      final track = _pages[i][index];
      if (track != null) {
        if (i > 0) _pages.insert(0, _pages.removeAt(i));
        return track;
      }
    }
    return null;
  }

  Future<void> read(int index) async {
    RangeError.checkValidIndex(index, this, 'index', total);
    if (this[index] != null) return;
    // Read adjacent pages without overlaps while scrolling in either direction.
    var offset = index - _pageSize ~/ 2;
    for (final page in _pages) {
      final end = page.offset + page.tracks.length;
      if (index >= end && index - end < _pageSize ~/ 2) {
        offset = end;
        break;
      }
      if (index < page.offset && page.offset - index <= _pageSize ~/ 2) {
        offset = page.offset - _pageSize;
        break;
      }
    }
    final page = await _queue.window(
      offset: math.max(0, offset),
      limit: _pageSize,
      revision: revision,
    );
    if (page.total != total || page[index] == null) {
      throw PlatformException(code: 'queueChanged');
    }
    _pages.insert(0, page);
    if (_pages.length > _capacity) _pages.removeLast();
  }
}
