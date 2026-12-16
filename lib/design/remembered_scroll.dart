import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';

import 'page_memory.dart';

/// Restores a scroll position once the list has laid out its data. Paginated
/// lists can fetch the next window while approaching a remembered position.
class RememberedScroll {
  RememberedScroll() {
    controller.addListener(_record);
  }

  late final controller = ScrollController(
    keepScrollOffset: false,
    onAttach: (_) => _scheduleRestore(),
  );
  final _localMemory = PageMemory();
  late PageMemory _memory;
  String? _key;
  bool _persist = true, _scheduled = false, _disposed = false;
  bool _ready = false;
  double? _target;
  VoidCallback? _loadMore;

  bool get restoring => _target != null;

  void restore(
    BuildContext context,
    String key, {
    bool ready = true,
    bool persist = true,
    VoidCallback? loadMore,
  }) {
    if (_key != key) {
      _memory = PageMemory.maybeOf(context) ?? _localMemory;
      _key = key;
      _target = _memory.offset(key);
    }
    _persist = persist;
    _ready = ready;
    _loadMore = loadMore;
    _scheduleRestore();
  }

  void _scheduleRestore() {
    if (_target == null || _scheduled || !_ready) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final target = _target;
      if (_disposed || !_ready || target == null || !controller.hasClients) {
        return;
      }
      final position = controller.position;
      if (!position.hasContentDimensions) return;
      if (target > position.maxScrollExtent) {
        final frontier = position.maxScrollExtent;
        final moved = position.pixels != frontier;
        // Lazy slivers can retain the previous max extent until they lay out
        // rows near the end. Keep the target while advancing to that boundary.
        if (moved) controller.jumpTo(frontier);
        if (_loadMore case final load?) {
          load();
          return;
        }
        if (moved) {
          _scheduleRestore();
          WidgetsBinding.instance.ensureVisualUpdate();
          return;
        }
      }
      _target = null;
      final offset = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (position.pixels != offset) controller.jumpTo(offset);
    });
  }

  void reset() {
    if (_key case final key?) _memory.setOffset(key, 0, persist: _persist);
    _target = 0;
    if (controller.hasClients) controller.jumpTo(0);
  }

  void _record() {
    if (!controller.hasClients) return;
    final position = controller.position;
    if (_target != null &&
        position.userScrollDirection != ScrollDirection.idle) {
      _target = null;
    }
    if (_target != null || !_ready || !position.hasContentDimensions) return;
    if (_key case final key?) {
      _memory.setOffset(
        key,
        position.pixels.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
        persist: _persist,
      );
    }
  }

  void dispose() {
    _disposed = true;
    controller.dispose();
  }
}
