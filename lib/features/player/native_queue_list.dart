import 'dart:async';
import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/action_sheet.dart';
import '../../design/icon_button.dart';
import '../library/device_playlist_actions.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/presence.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/swap.dart';
import '../../design/swipe_remove.dart';
import '../../l10n/localization.dart';
import '../../design/motion.dart';
import 'player_controller.dart';
import 'queue_motion.dart';
import 'queue_row.dart';
import 'smart_radio_controls.dart';
import '../library/track.dart' show formatDuration;
import '../library/track_search.dart';
import '../../design/echo_dialog.dart';

/// Only reads the full native timeline when the queue is visible.
class NativeQueueList extends StatefulWidget {
  const NativeQueueList({super.key, required this.player});
  final PlayerController player;

  @override
  State<NativeQueueList> createState() => _NativeQueueListState();
}

class _NativeQueueListState extends State<NativeQueueList> {
  static const _queue = LocalPlaybackQueue();
  LocalQueueSnapshot? _snapshot;
  (int, bool, int?, int?)? _observed;
  // Display positions map to playlist occurrences, never to track IDs.
  List<int>? _shuffleOrder;
  bool _showOriginal = false;
  int _request = 0;
  bool _busy = false;
  bool get _editsLocked => widget.player.queueEditsLocked;
  bool _loadFailed = false;
  String? _message;
  List<String> _terms = const [];
  List<int>? _matches;
  List<String>? _text;

  /// 正在收起、收完才提交移除的那一行（快照里的下标）。
  int? _leaving;

  /// 每次编辑结束加一：移除失败、快照没变时，滑出去的行也能复位。
  int _edits = 0;

  final _search = TextEditingController();

  /// 第一次拿到队列时建立：打开就停在当前曲目，上面露出上两首。
  ScrollController? _scroll;

  /// 上一次看到的当前曲目；换歌时列表从它顺滑跟到新的。
  int? _current;

  static double _offsetOf(int index) =>
      math.max(0, index - 2) * QueueRow.height;

  List<int>? get _order =>
      _showOriginal || widget.player.playMode != PlayMode.shuffle
      ? null
      : _shuffleOrder;

  int? get _currentPosition =>
      _order == null ? widget.player.nativeState.queueIndex : 0;

  List<int>? _traversal(LocalQueueSnapshot snapshot) {
    final state = widget.player.nativeState;
    final current = state.queueIndex;
    final order = snapshot.shuffleOrder;
    final count = snapshot.tracks.length;
    if (!state.shuffle ||
        current == null ||
        snapshot.revision != state.queueRevision ||
        order == null ||
        count < 2 ||
        order.length != count ||
        order.any((i) => i < 0 || i >= count) ||
        order.toSet().length != count) {
      return null;
    }
    final start = order.indexOf(current);
    if (start < 0) return null;
    final next = order[(start + 1) % count];
    if (state.shuffledNextIndex != null && state.shuffledNextIndex != next)
      return null;
    if (state.shuffledNext != null &&
        state.shuffledNext!.id != snapshot.tracks[next].id)
      return null;
    return [...order.skip(start), ...order.take(start)];
  }

  void _filter() {
    final tracks = _snapshot?.tracks;
    if (_terms.isEmpty || tracks == null) {
      _matches = null;
      return;
    }
    final keys = _text ??= [
      for (final row in tracks)
        '${row.title}\n${row.artist}\n${row.album}'.toLowerCase(),
    ];
    _matches = [
      for (final i in _order ?? List.generate(keys.length, (index) => index))
        if (_terms.every(keys[i].contains)) i,
    ];
  }

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    widget.player.removeListener(_changed);
    _search.dispose();
    _scroll?.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final state = widget.player.nativeState;
    final key = (
      state.queueRevision,
      state.shuffle,
      state.shuffle ? state.queueIndex : null,
      state.shuffle ? state.shuffledNextIndex : null,
    );
    if (_observed != key) {
      _observed = key;
      if (!state.shuffle) _showOriginal = false;
      unawaited(_load());
    }
    _followCurrent();
    setState(() {});
  }

  void _followCurrent() {
    final from = _current;
    final to = _currentPosition;
    _current = to;
    final scroll = _scroll;
    if (scroll == null || from == to || _matches != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _current != to) return;
      followQueueCurrent(
        scroll,
        from: from,
        to: to,
        offsetOf: _offsetOf,
        duration: Motion.of(context, const Duration(milliseconds: 420)),
      );
    });
  }

  Future<void> _load() async {
    final request = ++_request;
    try {
      final snapshot = await _queue.snapshot();
      if (mounted && request == _request) {
        setState(() {
          // 收起途中队列被别处改动：旧下标已不可信，放弃这次移除。
          if (_leaving != null && snapshot.revision != _snapshot?.revision) {
            _leaving = null;
          }
          _snapshot = snapshot;
          _shuffleOrder = _traversal(snapshot);
          if (_loadFailed) _message = null;
          _loadFailed = false;
          _text = null;
          _filter();
        });
        _followCurrent();
      }
    } on Exception {
      if (mounted && request == _request) {
        setState(() {
          _loadFailed = true;
          _message = context.l10n.libraryActionFailed;
        });
      }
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
      );

  Future<void> _changeQueue(Future<void> Function(int revision) change) async {
    final snapshot = _snapshot;
    if (_busy || snapshot == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await change(snapshot.revision);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _message = error.code == 'queueChanged'
              ? context.l10n.queueChanged
              : context.l10n.libraryActionFailed,
        );
      }
    } on Exception {
      if (mounted) {
        setState(() => _message = context.l10n.libraryActionFailed);
      }
    } finally {
      await _load();
      if (mounted) {
        setState(() {
          _busy = false;
          _leaving = null;
          _edits++;
        });
      }
    }
  }

  /// 先把这一行收起，收完再提交；提交后整表按新版本重建，不会再跳一下。
  void _remove(int index) {
    if (_busy || _leaving != null) return;
    setState(() {
      _leaving = index;
      _message = null;
    });
  }

  void _locateCurrent() {
    FocusScope.of(context).unfocus();
    _search.clear();
    setState(() {
      _terms = const [];
      _matches = null;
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
    if (snapshot == null || _busy) return;
    final l = context.l10n;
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
        ('save', Icons.playlist_add_rounded, l.addToPlaylist),
        if (!_editsLocked && snapshot.tracks.length > 1)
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
    if (snapshot.revision != widget.player.nativeState.queueRevision) {
      setState(() => _message = l.queueChanged);
      return;
    }
    if (action == 'save') {
      try {
        await chooseDevicePlaylist(context, [
          for (final track in snapshot.tracks) track.id,
        ]);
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
    final revision = _snapshot?.revision;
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
    if (revision != _snapshot?.revision) {
      setState(() => _message = l10n.queueChanged);
      return;
    }
    await _edit(LocalQueueAction.clear);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final tracks = _snapshot?.tracks ?? const <LocalQueueTrack>[];
    final current = widget.player.nativeState.queueIndex;
    final smartState = widget.player.nativeState;
    if (tracks.isNotEmpty) {
      _scroll ??= ScrollController(
        initialScrollOffset: _offsetOf(_currentPosition ?? 0),
      );
    }
    final stale =
        _snapshot?.revision != widget.player.nativeState.queueRevision;
    final unavailable = stale || _busy || _loadFailed || _leaving != null;
    final locked = unavailable || _editsLocked;
    final shuffled = widget.player.playMode == PlayMode.shuffle;
    final order = _order;
    final next = shuffled ? widget.player.shuffledNext : null;
    final pending = tracks.indexed.any(
      (row) => row.$1 != current && row.$2.nextUp,
    );
    bool canStep(int from, int to) =>
        current != null &&
        to >= 0 &&
        to < tracks.length &&
        from != current &&
        to != current &&
        (from < current) == (to < current) &&
        tracks[from].nextUp == tracks[to].nextUp;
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
        BusyBar(busy: _snapshot == null && _message == null),
        if (widget.player.playMode == PlayMode.smartRadio) ...[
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
          child: _snapshot != null && tracks.isEmpty
              ? EchoEmptyState(
                  key: const ValueKey('empty'),
                  icon: Icons.queue_music_rounded,
                  title: l10n.emptyQueueTitle,
                  detail: l10n.emptyQueueDetail,
                )
              : const SizedBox.shrink(key: ValueKey('rows')),
        ),
        if (tracks.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: EchoSearchField(
                    controller: _search,
                    hint: l10n.search,
                    onChanged: (value) => setState(() {
                      _terms = searchTerms(value);
                      _filter();
                    }),
                  ),
                ),
                EchoIconButton(
                  icon: _editsLocked
                      ? Icons.lock_outline_rounded
                      : Icons.more_horiz_rounded,
                  label: l10n.moreActions,
                  onTap: unavailable ? null : _actions,
                ),
                if (tracks.length > 1 && _terms.isEmpty && !_editsLocked)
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
          if (order == null && next != null && _matches == null)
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
          Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _matches?.isEmpty == true
                ? EchoEmptyState(
                    key: const ValueKey('none'),
                    icon: Icons.search_rounded,
                    title: l10n.searchNoResultsTitle(_search.text.trim()),
                    detail: l10n.searchNoResultsDetail,
                  )
                : const SizedBox(key: ValueKey('some'), width: double.infinity),
          ),
          Expanded(
            child: ReorderableListView.builder(
              scrollController: _scroll,
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: _matches?.length ?? tracks.length,
              onReorderItem: (from, to) {
                if (order == null &&
                    !pending &&
                    !locked &&
                    _matches == null &&
                    from != to) {
                  unawaited(
                    _edit(LocalQueueAction.move, index: from, destination: to),
                  );
                }
              },
              itemBuilder: (context, position) {
                final index =
                    _matches?[position] ?? order?[position] ?? position;
                final item = tracks[index];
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
                return Presence(
                  key: ValueKey((_snapshot!.revision, index)),
                  visible: _leaving != index,
                  onHidden: () =>
                      unawaited(_edit(LocalQueueAction.remove, index: index)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 左滑移除与行尾按钮同路：先收起，收完再提交。
                      SwipeRemove(
                        id: (_snapshot!.revision, index, _edits),
                        label: l10n.removeFromPlayQueue,
                        enabled: !locked && !playing,
                        onRemove: () async {
                          if (_busy || _leaving != null) return false;
                          _remove(index);
                          return true;
                        },
                        child: Semantics(
                          customSemanticsActions: locked || playing
                              ? null
                              : {
                                  CustomSemanticsAction(
                                    label: l10n.removeFromPlayQueue,
                                  ): () =>
                                      _remove(index),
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
                                    for (final reason in item.smartRadioReasons)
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
                                                : Icons.arrow_downward_rounded,
                                            size: 19,
                                            color: c.fg3,
                                          ),
                                        ),
                                      ),
                                if (order == null &&
                                    !pending &&
                                    !canRate &&
                                    !playing &&
                                    tracks.length > 1 &&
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
