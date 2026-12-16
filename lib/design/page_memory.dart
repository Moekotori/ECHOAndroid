import 'dart:async';

import 'package:flutter/widgets.dart';

import '../features/settings/settings_store.dart';

/// Local browsing state, stored separately from settings and backups.
class PageMemory {
  PageMemory({SettingsStore? store, Map<String, Object>? values})
    : _store = store,
      _values = {...?values};

  static Future<PageMemory> load(SettingsStore store) async =>
      PageMemory(store: store, values: await store.load());

  final SettingsStore? _store;
  final Map<String, Object> _values;
  final Map<String, double> _offsets = {};
  Timer? _timer;
  Future<void> _writes = Future<void>.value();
  bool _dirty = false;

  T? read<T>(String key) => switch (_values[key]) {
    final T value => value,
    _ => null,
  };

  E? choice<E extends Enum>(String key, List<E> choices) {
    final name = read<String>(key);
    return choices.where((choice) => choice.name == name).firstOrNull;
  }

  int index(String key, int count, {int fallback = 0}) {
    final value = read<num>(key);
    return value != null && value >= 0 && value < count
        ? value.toInt()
        : fallback;
  }

  double offset(String key) {
    final value = _offsets[key] ?? read<num>('scroll/$key');
    return value != null && value.isFinite && value > 0 ? value.toDouble() : 0;
  }

  void setOffset(String key, double value, {bool persist = true}) {
    if (!value.isFinite) return;
    _offsets.remove(key);
    _offsets[key] = value;
    if (_offsets.length > 192) _offsets.remove(_offsets.keys.first);
    if (persist) write('scroll/$key', value > 0 ? value.round() : null);
  }

  void write(String key, Object? value) {
    if (_values[key] == value) return;
    _values.remove(key);
    if (value != null) _values[key] = value;
    const limit = 384;
    if (_values.length > limit) {
      final scroll = _values.keys.where((k) => k.startsWith('scroll/'));
      _values.remove(scroll.firstOrNull ?? _values.keys.first);
    }
    if (_store == null) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 250), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    final store = _store;
    if (store == null || !_dirty) return _writes;
    _dirty = false;
    final snapshot = Map<String, Object>.of(_values);
    return _writes = _writes.then((_) async {
      try {
        await store.save(snapshot);
      } on Exception {
        _dirty = true;
      }
    });
  }

  static PageMemory? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PageMemoryScope>()?.memory;
}

class PageMemoryScope extends InheritedWidget {
  const PageMemoryScope({
    super.key,
    required this.memory,
    required super.child,
  });

  final PageMemory memory;

  @override
  bool updateShouldNotify(PageMemoryScope oldWidget) =>
      !identical(memory, oldWidget.memory);
}
