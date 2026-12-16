import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../design/page_memory.dart';

/// A tag only restores routes whose builders can reconstruct them from IDs.
class RememberedRoutes extends NavigatorObserver {
  RememberedRoutes(this.memory, this.key);

  final PageMemory? memory;
  final String key;
  final _stack = <Route<dynamic>>[];

  List<RouteSettings> get saved {
    final raw = memory?.read<String>(key);
    if (raw == null) return const [];
    try {
      final values = jsonDecode(raw);
      if (values is! List) return const [];
      return [
        for (final value in values.take(16))
          if (value case {'name': final String name, 'arg': final Object? arg})
            RouteSettings(name: name, arguments: arg),
      ];
    } on FormatException {
      return const [];
    }
  }

  void _save() {
    final settings = [
      for (final route in _stack)
        if (route.settings.name case final name?
            when name.startsWith('memory/'))
          {'name': name, 'arg': route.settings.arguments},
    ];
    memory?.write(
      key,
      settings.isEmpty ? null : jsonEncode(settings.take(16).toList()),
    );
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _save();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _save();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _save();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute == null || newRoute == null) return;
    final index = _stack.indexOf(oldRoute);
    if (index < 0) return;
    _stack[index] = newRoute;
    _save();
  }
}
