import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/page_activity.dart';
import '../../design/action_sheet.dart';
import '../../design/icon_button.dart';
import '../library/device_playlist_actions.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/swap.dart';
import '../../design/swipe_remove.dart';
import '../../l10n/localization.dart';
import '../../design/motion.dart';
import 'player_controller.dart';
import 'queue_motion.dart';
import 'queue_row.dart';
import 'queue_scroll_list.dart';
import 'queue_window.dart';
import 'smart_radio_controls.dart';
import '../library/track.dart' show formatDuration;
import '../library/track_search.dart';
import '../../design/echo_dialog.dart';

/// Browsing reads nearby rows. Search and shuffled traversal need all rows.
class NativeQueueList extends StatefulWidget {
  const NativeQueueList({super.key, required this.player});
  final PlayerController player;

  @override
  State<NativeQueueList> createState() => _NativeQueueListState();
}

/// 只在快照变化时校验一次排列。切歌时只移动起点，保持原始队列下标。
class _ShuffleView extends ListBase<int> {
  _ShuffleView(this.order, this.positions, this.start);

  final List<int> order, positions;
  final int start;

  static _ShuffleView? parse(List<int>? order, int count) {
    if (order == null || count < 2 || order.length != count) return null;
    final positions = List.filled(count, -1);
    for (var i = 0; i < count; i++) {
      final item = order[i];
      if (item < 0 || item >= count || positions[item] >= 0) return null;
      positions[item] = i;
    }
    return _ShuffleView(order, positions, 0);
  }

  _ShuffleView from(int index) =>
      _ShuffleView(order, positions, positions[index]);

  @override
  int get length => order.length;
  @override
  int operator [](int index) {
    RangeError.checkValidIndex(index, this);
    return order[(start + index) % length];
  }

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('read-only');
  @override
  set length(int value) => throw UnsupportedError('read-only');
}

class _NativeQueueListState extends State<NativeQueueList>
    with SingleTickerProviderStateMixin, PageActivity {
  static const _queue = LocalPlaybackQueue();
  LocalQueueSnapshot? _snapshot;
  QueueWindow? _window;
  Object? _fetching;
  int? get _revision => _snapshot?.revision ?? _window?.revision;
  int get _total => _snapshot?.tracks.length ?? _window?.total ?? 0;
  LocalQueueTrack? _trackAt(int index) =>
      _snapshot?.tracks.elementAtOrNull(index) ?? _window?[index];
  Object? _observed;
  Object? _orderKey;
  _ShuffleView? _permutation;
  List<int> _manual = const [];
  bool _needsSnapshot = true;
  Object? _reading;
  Object get _version {
    final state = widget.player.nativeState;
    return (state.queueRevision, state.shuffle, state.shuffleRevision);
  }

  // Display positions map to playlist occurrences, never to track IDs.
  List<int>? _shuffleOrder;
  bool _showOriginal = false;
  int _request = 0;
  int? _searchRequest;
  bool _busy = false;
  bool get _editsLocked => widget.player.queueEditsLocked;
  bool _loadFailed = false;
  String? _message;
  List<String> _terms = const [];
  List<int>? _matches;
  List<String>? _text;

  /// 动画由队列持有。搜索或滚动移走行组件时，仍然能完成收起和提交。
  late final _collapse = AnimationController(vsync: this, value: 1);
  late final _height = _collapse.drive(CurveTween(curve: Motion.exit));
  int? _leaving;

  /// 每次编辑结束加一：移除失败、快照没变时，滑出去的行也能复位。
  int _edits = 0;

  final _search = TextEditingController();

  /// 第一次拿到队列时建立：打开就停在当前曲目，上面露出上两首。
  ScrollController? _scroll;

  int get _focus {
    final scroll = _scroll;
    return scroll != null && scroll.hasClients
        ? scroll.offset ~/ QueueRow.height
        : widget.player.nativeState.queueIndex ?? 0;
  }

  /// 上一次看到的当前曲目；换歌时列表从它顺滑跟到新的。
  int? _current;

  static double _offsetOf(int index) =>
      math.max(0, index - 2) * QueueRow.height;

  List<int>? get _order =>
      _showOriginal || widget.player.playMode != PlayMode.shuffle
      ? null
      : _shuffleOrder;

  int? get _currentPosition {
    if (_order != null) return 0;
    // The engine and controller can report an edit in separate frames.
    // A playlist index is not a scroll position in the shuffled view.
    if (!_showOriginal &&
        widget.player.playMode == PlayMode.shuffle &&
        (_busy ||
            _reading != null ||
            _revision != widget.player.nativeState.queueRevision)) {
      return _current ?? 0;
    }
    return widget.player.nativeState.queueIndex;
  }

  List<int>? _traversal(LocalQueueSnapshot snapshot) {
    final state = widget.player.nativeState;
    final current = state.queueIndex;
    final permutation = _permutation;
    if (!state.shuffle ||
        current == null ||
        permutation == null ||
        snapshot.revision != state.queueRevision ||
        state.shuffleRevision != snapshot.shuffleRevision ||
        current < 0 ||
        current >= permutation.length ||
        (state.trackId != null &&
            snapshot.tracks[current].id != state.trackId)) {
      return null;
    }
    final order = permutation.from(current);
    final next = order[1];
    if (state.shuffledNextIndex != null && state.shuffledNextIndex != next) {
      return null;
    }
    if (state.shuffledNext != null &&
        state.shuffledNext!.id != snapshot.tracks[next].id) {
      return null;
    }
    return order;
  }

  // MediaController can acknowledge a removal before ExoPlayer publishes
  // its new permutation. Carry surviving occurrences across that gap only.
  List<int>? _survivingOrder(LocalQueueSnapshot incoming) {
    final old = _snapshot;
    final order = _shuffleOrder;
    if (!widget.player.nativeState.shuffle ||
        old == null ||
        order == null ||
        incoming.tracks.length < 2) {
      return null;
    }
    final state = widget.player.nativeState;
    final current = state.queueIndex;
    final sameRevision =
        old.revision == incoming.revision &&
        old.tracks.length == incoming.tracks.length;
    final agrees =
        state.queueRevision == incoming.revision &&
        current != null &&
        current >= 0 &&
        current < incoming.tracks.length &&
        (state.trackId == null || state.trackId == incoming.tracks[current].id);
    final List<int> surviving;
    final int anchor;
    if (sameRevision) {
      surviving = order;
      anchor = agrees ? current : order.first;
    } else {
      final indices = <String, int>{
        for (final (i, row) in incoming.tracks.indexed) ?row.entryId: i,
      };
      if (indices.length != incoming.tracks.length) return null;
      final kept = <int>{
        for (final i in order) ?indices[old.tracks[i].entryId],
      };
      if (kept.isEmpty) return null;
      final previous = indices[old.tracks[order.first].entryId];
      if (!agrees && previous == null) return null;
      anchor = agrees ? current : previous!;
      surviving = (kept..addAll(indices.values)).toList();
    }
    // An automatic transition and a replacement may arrive in either order.
    // Rotate the surviving sequence at the current occurrence, even when
    // the host did not change the playlist revision on a track change.
    final next = state.shuffledNextIndex;
    final promote =
        agrees &&
        next != null &&
        next != anchor &&
        next >= 0 &&
        next < incoming.tracks.length &&
        (state.shuffledNext == null ||
            state.shuffledNext!.id == incoming.tracks[next].id);
    if (anchor == surviving.first && (!promote || next == surviving[1])) {
      return surviving;
    }
    final start = surviving.indexOf(anchor);
    return [
      anchor,
      if (promote) next,
      for (var offset = 1; offset < surviving.length; offset++)
        if (!promote || surviving[(start + offset) % surviving.length] != next)
          surviving[(start + offset) % surviving.length],
    ];
  }

  void _filter({List<String>? previousTerms}) {
    final snapshot = _snapshot;
    final tracks = snapshot?.tracks;
    if (_terms.isEmpty || tracks == null) {
      _matches = null;
      if (snapshot != null &&
          !widget.player.nativeState.shuffle &&
          QueueWindow.needsPaging(snapshot.tracks.length)) {
        _window = QueueWindow.fromSnapshot(snapshot, _focus, _manual);
        _snapshot = null;
        _text = null;
        _permutation = _shuffleOrder = null;
      }
      return;
    }
    final keys = _text ??= [
      for (final row in tracks)
        '${row.title}\n${row.artist}\n${row.album}'.toLowerCase(),
    ];
    // Only typed refinements can reuse the previous subset. A backspace,
    // new snapshot or changed shuffle order must reconsider all occurrences.
    final previous = _matches;
    final narrow =
        previous != null &&
        previousTerms != null &&
        previousTerms.every((old) => _terms.any((term) => term.contains(old)));
    final order = narrow ? previous : _order;
    final filtered = <int>[];
    final count = order?.length ?? keys.length;
    for (var i = 0; i < count; i++) {
      final index = order?[i] ?? i;
      if (_terms.every(keys[index].contains)) filtered.add(index);
    }
    _matches = filtered;
  }

  @override
  void onPageActivityChanged(bool active) {
    if (active) {
      widget.player.addListener(_changed);
      _changed();
    } else {
      widget.player.removeListener(_changed);
      _request++;
      if (_reading != null) _needsSnapshot = true;
      if (_fetching != null) _observed = null;
      _reading = null;
      _fetching = null;
    }
  }

  @override
  void didUpdateWidget(NativeQueueList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player == widget.player) return;
    oldWidget.player.removeListener(_changed);
    _collapse.stop();
    _leaving = null;
    _busy = false;
    _edits++;
    _loadFailed = false;
    _message = null;
    _showOriginal = false;
    _current = null;
    _request++;
    _reading = null;
    _snapshot = null;
    _window = null;
    _fetching = null;
    _observed = _orderKey = null;
    _shuffleOrder = _permutation = null;
    _text = null;
    _matches = null;
    _needsSnapshot = true;
    if (pageActive) onPageActivityChanged(true);
  }

  @override
  void dispose() {
    widget.player.removeListener(_changed);
    _search.dispose();
    _collapse.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted || !pageActive) return;
    final state = widget.player.nativeState;
    final orderKey = (
      state.queueRevision,
      state.shuffle,
      state.shuffleRevision,
      state.queueIndex,
      state.trackId,
      state.shuffledNextIndex,
      state.shuffledNext?.id,
    );
    final key = (
      orderKey,
      widget.player.playing,
      widget.player.playMode,
      _editsLocked,
      state.smartRadioStrategy,
      state.smartRadioLoading,
      state.shuffledNext,
    );
    if (_observed == key && !_needsSnapshot) return;
    _observed = key;
    if (_orderKey != orderKey || _needsSnapshot) {
      _orderKey = orderKey;
      final snapshot = _snapshot;
      if (!state.shuffle) _showOriginal = false;
      final previous = _shuffleOrder;
      final changed = _revision != state.queueRevision;
      // Keep the last verified ordering on the old, disabled rows while the
      // native edit is in flight. It never indexes the replacement snapshot.
      final verified = changed || snapshot == null
          ? null
          : _traversal(snapshot);
      _shuffleOrder =
          verified ??
          (state.shuffle && snapshot != null
              ? (changed ? previous : _survivingOrder(snapshot))
              : null);
      if (previous != null || _shuffleOrder != null) _filter();
      final verifyOrder = state.shuffle && _total > 1 && verified == null;
      if (!_busy &&
          _reading != _version &&
          (changed || verifyOrder || _needsSnapshot)) {
        final current = state.queueIndex;
        final sameItem =
            current != null &&
            current >= 0 &&
            snapshot?.tracks.elementAtOrNull(current)?.id == state.trackId;
        unawaited(_load(reuse: !changed && sameItem && !_needsSnapshot));
      }
    }
    _followCurrent();
    setState(() {});
  }

  void _followCurrent() {
    final from = _current;
    final to = _currentPosition;
    _current = to;
    final scroll = _scroll;
    if (scroll == null || from == to || _terms.isNotEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !pageActive || _current != to) return;
      followQueueCurrent(
        scroll,
        from: from,
        to: to,
        offsetOf: _offsetOf,
        duration: Motion.of(context, const Duration(milliseconds: 420)),
      );
    });
  }

  Future<void> _load({
    bool reuse = false,
    bool retryChanged = true,
    bool searchOnly = false,
  }) async {
    if (!mounted) return;
    _needsSnapshot = !pageActive;
    if (!pageActive) return;
    _reading = _version;
    final request = ++_request;
    if (searchOnly) _searchRequest = request;
    _fetching = null;
    bool active() => mounted && request == _request && pageActive;
    try {
      final state = widget.player.nativeState;
      final first = !reuse && !state.shuffle && _terms.isEmpty
          ? await QueueWindow.firstPage(_focus, includeNextUp: true)
          : null;
      if (!active()) return;
      final complete = first?.complete;
      final needsAll = first == null || (_terms.isNotEmpty && complete == null);
      final snapshot = needsAll
          ? await _queue.snapshot(
              reuse: reuse ? _snapshot : null,
              isCurrent: active,
            )
          : complete;
      if (active()) {
        setState(() {
          // 收起途中队列被别处改动：旧下标已不可信，放弃这次移除。
          if (_leaving != null &&
              (snapshot?.revision ?? first?.revision) != _revision) {
            _collapse.stop();
            _leaving = null;
          }
          if (!identical(snapshot?.tracks, _snapshot?.tracks)) {
            _text = null;
            _manual =
                snapshot?.tracks.indexed
                    .where((pair) => pair.$2.nextUp)
                    .take(2)
                    .map((pair) => pair.$1)
                    .toList() ??
                const [];
          }
          _permutation = _ShuffleView.parse(
            snapshot?.shuffleOrder,
            snapshot?.tracks.length ?? 0,
          );
          _shuffleOrder = snapshot == null
              ? null
              : _traversal(snapshot) ?? _survivingOrder(snapshot);
          _window = snapshot == null ? QueueWindow(first!) : null;
          _snapshot = snapshot;
          if (_loadFailed) _message = null;
          _loadFailed = false;
          _filter();
        });
        _reading = null;
        _followCurrent();
      }
    } on Exception catch (error) {
      if (mounted && request == _request) {
        // A replacement may arrive between pages of a large queue. Restart
        // the read once without repeating the user's edit.
        if (retryChanged &&
            pageActive &&
            error is PlatformException &&
            error.code == 'queueChanged') {
          await _load(retryChanged: false);
          return;
        }
        setState(() {
          _loadFailed = true;
          _message = context.l10n.libraryActionFailed;
        });
      }
    } finally {
      if (request == _request) _reading = null;
    }
  }

  // One outstanding read per visible queue. When it finishes, the next build
  // asks only for rows still in the viewport or the scroll cache.
  Future<void> _fetchRow(int index) async {
    final window = _window;
    if (window == null ||
        _fetching != null ||
        _reading != null ||
        _busy ||
        _loadFailed ||
        !pageActive) {
      return;
    }
    final token = _fetching = Object();
    bool active() =>
        mounted && pageActive && _fetching == token && _window == window;
    try {
      await window.read(index);
      if (active()) setState(() {});
    } on Exception catch (error) {
      if (!active()) return;
      if (error is PlatformException && error.code == 'queueChanged') {
        await _load(retryChanged: false);
      } else {
        setState(() {
          _loadFailed = true;
          _message = context.l10n.libraryActionFailed;
        });
      }
    } finally {
      if (_fetching == token) _fetching = null;
    }
  }

  Future<void> _edit(LocalQueueAction action, {int? index, int? destination}) =>
      _changeQueue(
        (revision) => _queue.edit(
          action,
          revision,
          index: index,
          destination: destination,
        ),
        indexOnly: action == LocalQueueAction.play,
      );

  Future<void> _changeQueue(
    Future<void> Function(int revision) change, {
    bool indexOnly = false,
  }) async {
    final revision = _revision;
    if (_busy || revision == null) return;
    final edit = _edits;
    var applied = false;
    bool active() => mounted && edit == _edits;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await change(revision);
      applied = true;
    } on PlatformException catch (error) {
      if (active()) {
        setState(
          () => _message = error.code == 'queueChanged'
              ? context.l10n.queueChanged
              : context.l10n.libraryActionFailed,
        );
      }
    } on Exception {
      if (active()) {
        setState(() => _message = context.l10n.libraryActionFailed);
      }
    } finally {
      if (active() &&
          (!indexOnly ||
              !applied ||
              revision != widget.player.nativeState.queueRevision)) {
        await _load();
      }
      if (active()) {
        setState(() {
          _busy = false;
          _leaving = null;
          _edits++;
        });
        // If the engine installed its shuffle order during the edit, the
        // listener could not start a read while the rows were locked.
        final state = widget.player.nativeState;
        if (!_loadFailed &&
            pageActive &&
            state.shuffle &&
            (_snapshot?.shuffleRevision != state.shuffleRevision ||
                _snapshot?.revision != state.queueRevision)) {
          await _load(reuse: _snapshot?.revision == state.queueRevision);
        }
        if (mounted) _followCurrent();
      }
    }
  }

  Future<bool> _remove(int index, int revision) async {
    if (_busy ||
        _leaving != null ||
        _editsLocked ||
        _loadFailed ||
        revision != _revision ||
        revision != widget.player.nativeState.queueRevision ||
        index == widget.player.nativeState.queueIndex) {
      return false;
    }
    setState(() {
      _leaving = index;
      _message = null;
    });
    _collapse.duration = Motion.of(context, Motion.medium * .8);
    try {
      await _collapse.reverse(from: 1).orCancel;
    } on TickerCanceled {
      return false;
    }
    if (!mounted || _leaving != index) return false;
    if (!pageActive ||
        _editsLocked ||
        _loadFailed ||
        revision != _revision ||
        revision != widget.player.nativeState.queueRevision ||
        index == widget.player.nativeState.queueIndex) {
      setState(() {
        _leaving = null;
        _edits++;
        _message = context.l10n.queueChanged;
      });
      return false;
    }
    await _edit(LocalQueueAction.remove, index: index);
    return true;
  }

  void _locateCurrent() {
    FocusScope.of(context).unfocus();
    _search.clear();
    setState(() {
      _terms = const [];
      _filter();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = _currentPosition;
      final scroll = _scroll;
      if (current == null || scroll == null || !scroll.hasClients) return;
      final offset = math.min(
        _offsetOf(current),
        scroll.position.maxScrollExtent,
      );
      final duration = Motion.of(context, const Duration(milliseconds: 300));
      if (duration == Duration.zero) {
        scroll.jumpTo(offset);
      } else {
        unawaited(
          scroll.animateTo(
            offset,
            duration: duration,
            curve: Motion.emphasized,
          ),
        );
      }
    });
  }

  Future<void> _actions() async {
    final snapshot = _snapshot;
    final revision = _revision;
    if (revision == null || _busy) return;
    final l = context.l10n;
    // Capture the visible occurrences, including repeats and shuffle order,
    // against the same revision used by the menu and the write below.
    final matches = _matches;
    FocusScope.of(context).unfocus();
    final action = await showActionSheet<String>(
      context,
      title: l.playQueue,
      rows: [
        ('locate', Icons.my_location_rounded, l.locateNowPlaying),
        if (widget.player.playMode == PlayMode.shuffle && _shuffleOrder != null)
          _showOriginal
              ? ('order', Icons.shuffle_rounded, l.nextInShuffle)
              : (
                  'order',
                  Icons.format_list_numbered_rounded,
                  l.originalQueueOrder,
                ),
        if (matches != null && matches.isNotEmpty && matches.length < _total)
          (
            'matches',
            Icons.playlist_add_rounded,
            l.queueAddMatches(matches.length),
          ),
        (
          'save',
          Icons.queue_music_rounded,
          matches == null ? l.addToPlaylist : l.queueAddAll(_total),
        ),
        if (!_editsLocked && _total > 1)
          ('shuffle', Icons.shuffle_rounded, l.reshuffleQueue),
        (
          'lock',
          _editsLocked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
          _editsLocked ? l.unlockQueueEdits : l.lockQueueEdits,
        ),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'locate') return _locateCurrent();
    if (action == 'order') {
      _showOriginal = !_showOriginal;
      _current = _currentPosition;
      return _locateCurrent();
    }
    if (action == 'lock') {
      setState(() => widget.player.queueEditsLocked = !_editsLocked);
      return;
    }
    if (revision != _revision ||
        revision != widget.player.nativeState.queueRevision) {
      setState(() => _message = l.queueChanged);
      return;
    }
    if (action == 'save' || action == 'matches') {
      try {
        final full =
            snapshot ??
            await _queue.snapshot(
              isCurrent: () => mounted && _revision == revision,
            );
        if (!mounted) return;
        if (full.revision != revision ||
            revision != _revision ||
            revision != widget.player.nativeState.queueRevision) {
          setState(() => _message = l.queueChanged);
          return;
        }
        final ids = action == 'matches'
            ? [for (final i in matches!) full.tracks[i].id]
            : [for (final track in full.tracks) track.id];
        await chooseDevicePlaylist(
          context,
          ids,
          fromQueue: true,
          queueRevision: revision,
        );
      } on Exception {
        if (mounted) setState(() => _message = l.libraryActionFailed);
      }
    } else if (action == 'shuffle') {
      if (widget.player.playMode == PlayMode.shuffle) {
        await _edit(LocalQueueAction.reshuffle);
      } else {
        widget.player.playMode = PlayMode.shuffle;
      }
    }
  }

  Future<void> _confirmClear() async {
    final revision = _revision;
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.clearQueue),
        content: Text(l10n.clearQueueKeepsCurrent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.clearQueue),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (revision != _revision) {
      setState(() => _message = l10n.queueChanged);
      return;
    }
    await _edit(LocalQueueAction.clear);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final count = _total;
    final searching = _terms.isNotEmpty && _window != null;
    final current = widget.player.nativeState.queueIndex;
    final smartState = widget.player.nativeState;
    if (count > 0) {
      _scroll ??= ScrollController(
        keepScrollOffset: false,
        initialScrollOffset: _offsetOf(_currentPosition ?? 0),
      );
    }
    final stale = _revision != widget.player.nativeState.queueRevision;
    final unavailable =
        stale || searching || _busy || _loadFailed || _leaving != null;
    final locked = unavailable || _editsLocked;
    final shuffled = widget.player.playMode == PlayMode.shuffle;
    final order = _order;
    final next = shuffled ? widget.player.shuffledNext : null;
    final labelIndex =
        _matches != null ||
            current == null ||
            current < 0 ||
            current >= count ||
            widget.player.playMode == PlayMode.loopOne
        ? null
        : order == null
        ? current
        : order.first == current
        ? 0
        : order.indexOf(current);
    final pending = (_window?.nextUpIndices ?? _manual).any(
      (i) => i != current,
    );
    bool canStep(int from, int to) =>
        current != null &&
        to >= 0 &&
        to < count &&
        from != current &&
        to != current &&
        (from < current) == (to < current) &&
        _trackAt(from)?.nextUp == _trackAt(to)?.nextUp;
    return Column(
      children: [
        Swap(
          resize: true,
          alignment: Alignment.topCenter,
          child: switch (_message) {
            final message? => ListTile(
              key: ValueKey(message),
              title: Text(message),
              trailing: _loadFailed
                  ? TextButton(
                      onPressed: () {
                        setState(() => _message = null);
                        unawaited(_load());
                      },
                      child: Text(l10n.retry),
                    )
                  : null,
            ),
            null => const SizedBox(
              key: ValueKey('none'),
              width: double.infinity,
            ),
          },
        ),
        BusyBar(busy: (_revision == null || searching) && _message == null),
        if (!keyboard && widget.player.playMode == PlayMode.smartRadio) ...[
          SmartRadioControls(
            strategy: smartState.smartRadioStrategy,
            locked: _busy,
          ),
          Semantics(
            label: smartState.smartRadioLoading
                ? l10n.smartRadioSelecting
                : null,
            liveRegion: smartState.smartRadioLoading,
            child: BusyBar(busy: smartState.smartRadioLoading),
          ),
        ],
        Swap(
          resize: true,
          child: _revision != null && count == 0
              ? EchoEmptyState(
                  key: const ValueKey('empty'),
                  icon: Icons.queue_music_rounded,
                  title: l10n.emptyQueueTitle,
                  detail: l10n.emptyQueueDetail,
                )
              : const SizedBox.shrink(key: ValueKey('rows')),
        ),
        if (count > 0) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: EchoSearchField(
                    controller: _search,
                    hint: l10n.search,
                    onChanged: (value) {
                      setState(() {
                        final previousTerms = _terms;
                        _terms = searchTerms(value);
                        if (_terms.isEmpty &&
                            _reading != null &&
                            _searchRequest == _request) {
                          _request++;
                          _reading = null;
                        }
                        _filter(previousTerms: previousTerms);
                      });
                      if (_terms.isNotEmpty &&
                          _window != null &&
                          _reading == null) {
                        unawaited(_load(searchOnly: true));
                      }
                    },
                  ),
                ),
                EchoIconButton(
                  icon: _editsLocked
                      ? Icons.lock_outline_rounded
                      : Icons.more_horiz_rounded,
                  label: l10n.moreActions,
                  onTap: unavailable ? null : _actions,
                ),
                if (count > 1 && _terms.isEmpty && !_editsLocked)
                  Pressable(
                    scale: .94,
                    semanticLabel: l10n.clearQueue,
                    onTap: locked ? null : _confirmClear,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      child: Text(
                        l10n.clearQueue,
                        style: TextStyle(
                          fontSize: 14,
                          color: locked ? c.fg3 : c.fg2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (!keyboard && order == null && next != null && _matches == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 18, 8),
              child: Row(
                children: [
                  Icon(Icons.shuffle_rounded, size: 17, color: c.fg2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${l10n.nextInShuffle}   ${next.title.isEmpty ? l10n.unknownTrack : next.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.fg),
                    ),
                  ),
                ],
              ),
            ),
          if (_matches?.isEmpty == true)
            Expanded(
              child: SingleChildScrollView(
                child: EchoEmptyState(
                  dense: true,
                  icon: Icons.search_rounded,
                  title: l10n.searchNoResultsTitle(_search.text.trim()),
                  detail: l10n.searchNoResultsDetail,
                ),
              ),
            )
          else
            Expanded(
              child: QueueScrollList(
                scrollController: _scroll,
                labelIndex: labelIndex == -1 ? null : labelIndex,
                itemCount: _matches?.length ?? count,
                onReorderItem: (from, to) {
                  if (order == null &&
                      !pending &&
                      !locked &&
                      _matches == null &&
                      from != to) {
                    unawaited(
                      _edit(
                        LocalQueueAction.move,
                        index: from,
                        destination: to,
                      ),
                    );
                  }
                },
                itemBuilder: (context, position) {
                  final index =
                      _matches?[position] ?? order?[position] ?? position;
                  final item = _trackAt(index);
                  final revision = _revision!;
                  if (item == null) {
                    unawaited(_fetchRow(index));
                    return SizedBox(
                      key: ValueKey(('loading', revision, index)),
                      height:
                          QueueRow.height +
                          (position == labelIndex ? QueueNextLabel.height : 0),
                    );
                  }
                  final playing = index == current;
                  final entryId = item.entryId;
                  final canRate =
                      widget.player.playMode == PlayMode.smartRadio &&
                      entryId != null &&
                      current != null &&
                      index == current + 1 &&
                      item.smartRadioReasons.isNotEmpty;
                  final title = item.title.isEmpty
                      ? l10n.unknownTrack
                      : item.title;
                  return SizeTransition(
                    key: ValueKey(entryId ?? (revision, index)),
                    sizeFactor: _leaving == index
                        ? _height
                        : const AlwaysStoppedAnimation(1.0),
                    alignment: Alignment.topCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 左滑和无障碍移除都按当前队列的版本和下标操作。
                        SwipeRemove(
                          id: (revision, index, _edits),
                          label: l10n.removeFromPlayQueue,
                          enabled: !locked && !playing,
                          onRemove: () => _remove(index, revision),
                          child: Semantics(
                            customSemanticsActions: locked || playing
                                ? null
                                : {
                                    CustomSemanticsAction(
                                      label: l10n.removeFromPlayQueue,
                                    ): () =>
                                        unawaited(_remove(index, revision)),
                                  },
                            child: QueueRow(
                              cover: CoverArt(
                                item.id.hashCode,
                                localTrackId: item.hasArtwork ? item.id : null,
                              ),
                              title: title,
                              subtitle: item.nextUp && !playing
                                  ? l10n.playNext
                                  : [
                                      if (item.artist.isNotEmpty) item.artist,
                                      for (final reason
                                          in item.smartRadioReasons)
                                        smartRadioReason(l10n, reason),
                                    ].join(' · '),
                              duration: item.duration > Duration.zero
                                  ? formatDuration(item.duration)
                                  : null,
                              place:
                                  current == null ||
                                      index > current ||
                                      (order != null && !playing)
                                  ? QueuePlace.upcoming
                                  : playing
                                  ? QueuePlace.current
                                  : QueuePlace.past,
                              playing: widget.player.playing,
                              onTap: unavailable || playing
                                  ? null
                                  : () => _edit(
                                      LocalQueueAction.play,
                                      index: index,
                                    ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (canRate) ...[
                                    IconButton(
                                      tooltip: l10n.addToQueue,
                                      icon: const Icon(
                                        Icons.playlist_add_rounded,
                                        size: 20,
                                      ),
                                      onPressed: locked
                                          ? null
                                          : () => _changeQueue(
                                              (revision) => smartRadioFeedback(
                                                index: index,
                                                revision: revision,
                                                entryId: entryId,
                                                keep: true,
                                              ),
                                            ),
                                    ),
                                    IconButton(
                                      tooltip: l10n.smartRadioReplace,
                                      icon: const Icon(
                                        Icons.skip_next_rounded,
                                        size: 20,
                                      ),
                                      onPressed: locked
                                          ? null
                                          : () => _changeQueue(
                                              (revision) => smartRadioFeedback(
                                                index: index,
                                                revision: revision,
                                                entryId: entryId,
                                                keep: false,
                                              ),
                                            ),
                                    ),
                                  ],
                                  if (order == null &&
                                      pending &&
                                      !locked &&
                                      _matches == null)
                                    for (final step in [-1, 1])
                                      if (canStep(index, index + step))
                                        Pressable(
                                          scale: .85,
                                          semanticLabel: step < 0
                                              ? l10n.linkQueueMoveUp
                                              : l10n.linkQueueMoveDown,
                                          onTap: () => _edit(
                                            LocalQueueAction.move,
                                            index: index,
                                            destination: index + step,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Icon(
                                              step < 0
                                                  ? Icons.arrow_upward_rounded
                                                  : Icons
                                                        .arrow_downward_rounded,
                                              size: 19,
                                              color: c.fg3,
                                            ),
                                          ),
                                        ),
                                  if (order == null &&
                                      !pending &&
                                      !canRate &&
                                      !playing &&
                                      count > 1 &&
                                      !locked &&
                                      _matches == null)
                                    ReorderableDragStartListener(
                                      index: index,
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Icon(
                                          Icons.drag_handle_rounded,
                                          size: 20,
                                          color: c.fg3,
                                          semanticLabel: l10n.reorderPlayQueue,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        QueueNextLabel(
                          label: order != null
                              ? l10n.nextInShuffle
                              : shuffled
                              ? l10n.originalQueueOrder
                              : l10n.upNext,
                          open:
                              playing &&
                              _matches == null &&
                              widget.player.playMode != PlayMode.loopOne,
                          player: widget.player,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ],
    );
  }
}
