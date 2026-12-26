import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/empty_state.dart';
import '../../design/search_field.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/device_track.dart';
import '../player/player_controller.dart';
import 'history_format.dart';
import 'history_recent.dart';

enum _Action { play, next, enqueue, copy, delete, export, prune, clear }

/// The recent tab has its own scope. Changing its filters never changes the rankings.
class HistoryTimeline extends StatefulWidget {
  const HistoryTimeline({
    super.key,
    required this.source,
    required this.now,
    this.recent,
  });
  final DeviceListeningHistory source;
  final DateTime now;
  final List<ListeningEvent>? recent;

  @override
  State<HistoryTimeline> createState() => _HistoryTimelineState();
}

class _HistoryTimelineState extends State<HistoryTimeline> {
  static const pageSize = 40;
  final _search = TextEditingController();
  final _events = <ListeningEvent>[];
  ListeningRange _range = ListeningRange.all;
  String _query = '';
  Timer? _debounce;
  bool _busy = false, _loading = true, _more = false, _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HistoryTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final recent = widget.recent;
    if (recent == null || identical(recent, oldWidget.recent) || _busy) return;
    final previous = oldWidget.recent;
    if (previous != null &&
        (previous.length != recent.length ||
            previous.firstOrNull?.id != recent.firstOrNull?.id)) {
      _load();
    } else if (_events.isNotEmpty) {
      final current = {for (final entry in recent) entry.id: entry};
      for (var i = 0; i < _events.length && i < pageSize; i++) {
        _events[i] = current[_events[i].id] ?? _events[i];
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    final token = ++_request;
    final cursor = append ? _events.lastOrNull : null;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows = await widget.source.events(
        range: _range,
        query: _query,
        before: cursor,
      );
      if (!mounted || token != _request) return;
      if (!append) _events.clear();
      _events.addAll(rows.take(pageSize));
      _more = rows.length > pageSize;
    } on Exception {
      if (mounted && token == _request) {
        if (!append) _events.clear();
        _failed = true;
      }
    } finally {
      if (mounted && token == _request) setState(() => _loading = false);
    }
  }

  void _filter(String value, {ListeningRange? range}) {
    if (value.trim() == _query && (range == null || range == _range)) return;
    _debounce?.cancel();
    _request++;
    setState(() {
      _query = value.trim();
      _range = range ?? _range;
      _events.clear();
      _loading = true;
      _failed = false;
      _more = false;
    });
    if (range != null || _query.isEmpty) {
      _load();
    } else {
      _debounce = Timer(const Duration(milliseconds: 240), _load);
    }
  }

  void _submit(String value) {
    if (_debounce?.isActive != true && !(_failed && _events.isEmpty)) return;
    _debounce?.cancel();
    unawaited(_load());
  }

  void _clear() {
    _search.clear();
    _filter('');
  }

  Future<bool> _confirm(String title, String detail) async =>
      await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(context.l10n.remove),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _act(_Action action, [ListeningEvent? event]) async {
    if (_busy) return;
    final l = context.l10n;
    final source = widget.source;
    setState(() => _busy = true);
    try {
      switch (action) {
        case _Action.next:
        case _Action.enqueue:
        case _Action.play:
          final item = await source.eventTrack(event!.trackId);
          if (!mounted) return;
          if (item == null) {
            showEchoToast(context, l.historyUnavailable);
            return;
          }
          final track = displayDeviceTrack(item);
          final player = PlayerScope.read(context);
          if (action == _Action.play) {
            player.play(track);
          } else {
            player.enqueue(track, next: action == _Action.next);
          }
          return;
        case _Action.copy:
          await Clipboard.setData(
            ClipboardData(
              text: [
                event!.title,
                event.artist,
              ].where((s) => s.isNotEmpty).join(' — '),
            ),
          );
          if (mounted) showEchoToast(context, l.historyCopied);
          return;
        case _Action.export:
          final count = await source.exportEvents(
            _range,
            _query,
            l.listeningHistory,
          );
          if (mounted && count != null) {
            showEchoToast(context, l.historyExported(count));
          }
          return;
        case _Action.delete:
          if (!await _confirm(l.historyRemoveEvent, event!.title) || !mounted) {
            return;
          }
          await source.deleteEvent(event.id);
        case _Action.prune:
          if (!await _confirm(l.historyPrune, l.historyPruneDetail) || !mounted) {
            return;
          }
          final count = await source.pruneEvents();
          if (mounted) showEchoToast(context, l.historyRemoved(count));
        case _Action.clear:
          if (!await _confirm(l.historyClearAll, l.historyClearDetail) ||
              !mounted) {
            return;
          }
          await source.clearEvents();
      }
      if (mounted) await _load();
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _menu([ListeningEvent? event]) {
    final l = context.l10n;
    return PopupMenuButton<_Action>(
      enabled: !_busy,
      tooltip: l.moreActions,
      onSelected: (action) => _act(action, event),
      itemBuilder: (context) => [
        if (event == null) ...[
          PopupMenuItem(value: _Action.export, child: Text(l.historyExport)),
          PopupMenuItem(value: _Action.prune, child: Text(l.historyPrune)),
          PopupMenuItem(value: _Action.clear, child: Text(l.historyClearAll)),
        ] else ...[
          PopupMenuItem(value: _Action.play, child: Text(l.play)),
          PopupMenuItem(value: _Action.next, child: Text(l.playNext)),
          PopupMenuItem(value: _Action.enqueue, child: Text(l.addToQueue)),
          PopupMenuItem(value: _Action.copy, child: Text(l.historyCopy)),
          PopupMenuItem(
            value: _Action.delete,
            child: Text(l.historyRemoveEvent),
          ),
        ],
      ],
    );
  }

  Widget _empty(BuildContext context) {
    final l = context.l10n;
    final limited = _range != ListeningRange.all;
    if (!limited && _query.isEmpty) {
      return EchoEmptyState(
        dense: true,
        title: l.historyEmpty,
        detail: l.historyEmptyDetail,
      );
    }
    return EchoEmptyState(
      dense: true,
      title: limited
          ? l.historyFilterEmpty(historyRangeLabel(l, _range))
          : l.searchNoResultsTitle(_query),
      action: limited ? l.historyAllDates : l.clearSearch,
      onAction: limited
          ? () => _filter(_query, range: ListeningRange.all)
          : _clear,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: EchoSearchField(
                    controller: _search,
                    hint: l.historySearch,
                    maxLength: 256,
                    onChanged: _filter,
                    onSubmitted: _submit,
                  ),
                ),
                PopupMenuButton<ListeningRange>(
                  tooltip: l.historyPickDates,
                  initialValue: _range,
                  onSelected: (range) => _filter(_query, range: range),
                  itemBuilder: (context) => [
                    for (final range in ListeningRange.values)
                      PopupMenuItem(
                        value: range,
                        child: Text(historyRangeLabel(l, range)),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 12, 0, 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(historyRangeLabel(l, _range)),
                        const Icon(Icons.expand_more_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
                _menu(),
              ],
            ),
          ),
        ),
        if (_events.isNotEmpty)
          HistoryRecent(
            events: _events,
            now: widget.now,
            onPlay: (entry) => _act(_Action.play, entry),
            actions: _menu,
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : _failed
                  ? EchoEmptyState(
                      dense: true,
                      title: l.historyLoadFailed,
                      action: l.retry,
                      onAction: () => _load(append: _events.isNotEmpty),
                    )
                  : _more
                  ? TextButton(
                      onPressed: () => _load(append: true),
                      child: Text(l.loadMore),
                    )
                  : _events.isEmpty
                  ? _empty(context)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}
