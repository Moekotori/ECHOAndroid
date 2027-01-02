import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:echo_platform/echo_platform.dart';

typedef _Key = (Object, int);

/// One read shared by mounted images, preloading and palette extraction.
class CoverRead {
  CoverRead._(this._key);

  final _Key _key;
  final _response = Completer<Uint8List?>();
  int _views = 0;
  bool _pinned = false;
  Uint8List? _bytes;

  Future<Uint8List?> get future => _response.future;
  Uint8List? get bytes => _bytes;
}

class _Lane {
  final waiting = ListQueue<CoverRead>();
  int active = 0;
}

/// Only queue native local and Navidrome reads. Custom sources manage their
/// own transports. Live session artwork stays outside this cache entirely.
class CoverByteCache {
  final _cached = <_Key, CoverRead>{};
  final _pending = <_Key, CoverRead>{};
  final _local = _Lane(), _cloud = _Lane();
  static const _maxBytes = 8 * 1024 * 1024;
  static const _maxEntries = 48;
  int _bytes = 0;

  _Lane? _lane(Object id) => switch (id) {
    String() => _local,
    CloudResource() => _cloud,
    _ => null,
  };

  bool contains((Object, int) key) =>
      _cached.containsKey(key) || _pending.containsKey(key);

  void clearCompleted() {
    _cached.clear();
    _bytes = 0;
  }

  CoverRead acquire(Object id, int size, {bool forView = false}) {
    final key = (id, size);
    final hit = _cached.remove(key);
    if (hit != null) return _cached[key] = hit;
    final pending = _pending[key];
    final read = pending ?? CoverRead._(key);
    if (forView) {
      read._views++;
    } else {
      // Palette and explicit preload callers do not have a row lifecycle.
      read._pinned = true;
    }
    final lane = _lane(id);
    if (pending != null) {
      if (!forView && lane != null && lane.waiting.remove(read)) {
        lane.waiting.addFirst(read);
      }
      return read;
    }
    _pending[key] = read;
    if (lane == null) {
      unawaited(_load(read));
    } else {
      if (forView) {
        lane.waiting.addLast(read);
      } else {
        lane.waiting.addFirst(read);
      }
      _drain(lane);
    }
    return read;
  }

  void release(CoverRead read) {
    if (_pending[read._key] != read) return;
    read._views--;
    if (read._views != 0 || read._pinned) return;
    // Started platform calls cannot be cancelled. They remain shareable.
    if (_lane(read._key.$1)?.waiting.remove(read) == true) {
      _pending.remove(read._key);
      read._response.complete(null);
    }
  }

  void _drain(_Lane lane) {
    while (lane.active < 2 && lane.waiting.isNotEmpty) {
      lane.active++;
      unawaited(_load(lane.waiting.removeFirst(), lane));
    }
  }

  Future<void> _load(CoverRead read, [_Lane? lane]) async {
    final (id, size) = read._key;
    try {
      Uint8List? bytes;
      try {
        bytes = await switch (id) {
          final String track => const LocalCollections().artwork(track, size),
          final CloudResource art => const NavidromeLibrary().artwork(
            art,
            size,
          ),
          final Future<Uint8List?> Function(int) load => load(size),
          _ => Future<Uint8List?>.value(),
        };
      } on Exception {
        // Missing artwork uses the generated fallback until a scan or eviction.
      }
      read._bytes = bytes;
      final length = bytes?.buffer.lengthInBytes ?? 0;
      if (_pending[read._key] == read && length <= _maxBytes) {
        while (_cached.length >= _maxEntries || _bytes + length > _maxBytes) {
          _evict(_cached.keys.first);
        }
        _cached[read._key] = read;
        _bytes += length;
      }
      read._response.complete(bytes);
    } catch (error, stack) {
      read._response.completeError(error, stack);
    } finally {
      if (_pending[read._key] == read) _pending.remove(read._key);
      if (lane != null) {
        lane.active--;
        _drain(lane);
      }
    }
  }

  void _evict(_Key key) {
    _bytes -= _cached.remove(key)?.bytes?.buffer.lengthInBytes ?? 0;
  }

  bool invalidateLocal({String? trackId, bool keepHits = false}) {
    bool matches(_Key key) =>
        trackId == null ? key.$1 is String : key.$1 == trackId;
    final evicted = _cached.keys
        .where(
          (key) => matches(key) && (!keepHits || _cached[key]!.bytes == null),
        )
        .toList();
    for (final key in evicted) {
      _evict(key);
    }
    final pending = _pending.keys.where(matches).toList();
    for (final key in pending) {
      final read = _pending.remove(key)!;
      if (_local.waiting.remove(read)) read._response.complete(null);
    }
    return evicted.isNotEmpty || pending.isNotEmpty;
  }
}
