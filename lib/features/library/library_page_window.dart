import 'package:flutter/widgets.dart';

/// Each view owns its pages. Page keys may be native page numbers or search cursors.
/// Coalesce layout misses and allow at most two reads at a time.
class LibraryPageWindow<T> {
  static const capacity = 6;
  final _pages = <int, List<T>>{};
  final _pending = <int>{};
  final _failed = <int>{};
  Iterable<MapEntry<int, List<T>>> get pages => _pages.entries;
  bool failed(int key) => _failed.contains(key);
  void retry(int key) => _failed.remove(key);

  List<T>? operator [](int key) {
    final page = _pages.remove(key);
    if (page != null) _pages[key] = page;
    return page;
  }

  void put(int key, List<T> rows) {
    _pages.remove(key);
    _pages[key] = rows;
    if (_pages.length > capacity) _pages.remove(_pages.keys.first);
    _failed.remove(key);
  }

  void request(
    int key, {
    required bool Function() active,
    required Future<List<T>> Function() read,
    required VoidCallback changed,
  }) {
    if (_pages.containsKey(key) ||
        failed(key) ||
        _pending.length >= 2 ||
        !_pending.add(key)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!active()) return;
        final rows = await read();
        if (active()) put(key, rows);
      } on Exception {
        if (active()) {
          _failed.add(key);
          if (_failed.length > capacity) _failed.remove(_failed.first);
        }
      } finally {
        _pending.remove(key);
        if (active()) changed();
      }
    });
  }
}
