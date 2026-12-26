import 'dart:math' as math;

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/swap.dart';
import '../../design/page_loader.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_widgets.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../connect/connected_device.dart';
import '../player/player_controller.dart';
import 'navidrome_track.dart';
import '../../design/echo_dialog.dart';

String navidromeAccountTitle(
  AppLocalizations l10n,
  NavidromeAccountView view,
) => switch (view) {
  NavidromeAccountView.queue => l10n.parityQueue,
  NavidromeAccountView.bookmarks => l10n.parityBookmarks,
  NavidromeAccountView.radio => l10n.radio,
  NavidromeAccountView.reports => l10n.parityReports,
};

class NavidromeAccountPage extends StatefulWidget {
  const NavidromeAccountPage({
    super.key,
    required this.library,
    required this.source,
    required this.view,
  });

  final NavidromeLibrary library;
  final String source;
  final NavidromeAccountView view;

  @override
  State<NavidromeAccountPage> createState() => _NavidromeAccountPageState();
}

class _NavidromeAccountPageState extends State<NavidromeAccountPage> {
  late Future<NavidromeAccountData> _future = _load(0);
  final _rows = <NavidromeRow>[];
  int _generation = 0;
  int _offset = 0;
  bool _busy = false;
  String? _queueRevision;
  bool get _queue => widget.view == NavidromeAccountView.queue;
  bool get _bookmarks => widget.view == NavidromeAccountView.bookmarks;
  bool get _radio => widget.view == NavidromeAccountView.radio;
  bool get _reports => widget.view == NavidromeAccountView.reports;

  Future<NavidromeAccountData> _load(int offset) async {
    final generation = ++_generation;
    if (_queue) _queueRevision = null;
    final data = await widget.library.account(
      widget.source,
      widget.view,
      offset: offset,
    );
    if (mounted && generation == _generation) {
      if (offset == 0) _rows.clear();
      _rows.addAll(data.rows);
      if (_queue && data.revision?.isNotEmpty == true) {
        setState(() => _queueRevision = data.revision);
      }
    }
    return data;
  }

  void _reload([int offset = 0]) {
    final future = _load(offset);
    future.ignore();
    setState(() {
      _offset = offset;
      _future = future;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showEchoToast(context, cloudError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _play(
    List<NavidromeRow> rows,
    int index,
    Duration position, {
    int? next,
  }) {
    if (rows.isEmpty || index < 0 || index >= rows.length) return;
    const limit = NavidromeLibrary.playbackQueueLimit;
    var start = 0;
    if (rows.length > limit) {
      showEchoToast(context, context.l10n.parityQueueLimit);
      start = (index - 50).clamp(0, rows.length - limit);
    }
    context
        .getInheritedWidgetOfExactType<ConnectedDevice>()
        ?.controller
        ?.setRemoteMode(false);
    PlayerScope.read(context).playCloudEntries(
      widget.source,
      [
        for (final row in rows.getRange(
          start,
          math.min(start + limit, rows.length),
        ))
          (navidromeTrack(widget.source, row), row.song!),
      ],
      index - start,
      from: position,
      entireQueue: true,
      continuation: start + limit < rows.length || next != null
          ? {
              'view': widget.view.name,
              if (_queue) 'revision': ?_queueRevision,
              'cursor': start + limit < rows.length ? start + limit : next,
            }
          : null,
    );
  }

  Future<void> _saveQueue() async {
    final revision = _queueRevision;
    final generation = _generation;
    if (_busy || revision == null) return;
    if (_rows.length > NavidromeLibrary.playbackQueueLimit) {
      final l10n = context.l10n;
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.paritySaveQueue),
          content: Text(l10n.navidromeReplaceLargeQueue),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.save),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    if (!mounted || generation != _generation || revision != _queueRevision) {
      return;
    }
    await _run(() async {
      try {
        await widget.library.savePlayingQueue(
          widget.source,
          revision: revision,
        );
      } finally {
        if (mounted) _reload();
      }
    });
  }

  Future<void> _bookmark([NavidromeRow? row]) async {
    final player = PlayerScope.read(context);
    final resource = player.nativeState.navidromeSong;
    if (row == null && resource?.sourceId != widget.source) {
      showEchoToast(context, context.l10n.parityQueueMismatch);
      return;
    }
    final id = row?.key ?? resource!.key;
    final position = row?.position ?? player.position.inMilliseconds;
    final data = await _edit(
      context,
      context.l10n.parityBookmarks,
      [context.l10n.parityComment],
      [row?.comment ?? ''],
    );
    if (!mounted || data == null) return;
    await _run(() async {
      await widget.library.change(
        widget.source,
        NavidromeChange.saveBookmark,
        song: id,
        position: position,
        comment: data.first,
      );
      if (mounted) _reload();
    });
  }

  Future<void> _editRadio([NavidromeRow? row]) async {
    final l10n = context.l10n;
    final data = await _edit(
      context,
      l10n.radio,
      [l10n.name, l10n.cloudAddress, l10n.parityHomepage],
      [row?.name ?? '', row?.stream ?? '', row?.homepage ?? ''],
    );
    if (!mounted || data == null) return;
    await _run(() async {
      await widget.library.change(
        widget.source,
        NavidromeChange.saveRadio,
        key: row?.key,
        name: data[0],
        stream: data[1],
        homepage: data[2],
      );
      if (mounted) _reload();
    });
  }

  Future<void> _remove(NavidromeRow row) async {
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.remove),
        content: Text(row.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await widget.library.change(
        widget.source,
        _radio ? NavidromeChange.deleteRadio : NavidromeChange.deleteBookmark,
        key: row.key,
        song: row.key,
      );
      if (mounted) _reload();
    });
  }

  Future<void> _playRadio(NavidromeRow row) => _run(() async {
    final broadcasts = BroadcastLibrary.device;
    if (broadcasts == null) return;
    await PlayerScope.read(context).startLocal(
      () => broadcasts.playRadio(
        BroadcastStation(
          id: '${widget.source}:${row.key}',
          name: row.name,
          url: row.stream,
        ),
      ),
    );
  });

  Future<void> _resolveReport(NavidromeRow row, bool retry) async {
    if (retry && row.state == 'unknown') {
      final l10n = context.l10n;
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.parityReportUnknown),
          content: Text(l10n.parityReportUnknownHelp),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.parityRetryReport),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    await _run(() async {
      await widget.library.resolveReport(widget.source, row.key, retry);
      if (mounted) _reload();
    });
  }

  Widget _reportRow(NavidromeRow row, AppLocalizations l10n) {
    final status = switch (row.state) {
      'pending' => l10n.parityReportPending,
      'sending' => l10n.parityReportSending,
      'sent' => l10n.parityReportSent,
      'dismissed' => l10n.parityReportDismissed,
      'rejected' => l10n.parityReportRejected,
      _ => l10n.parityReportUnknown,
    };
    final date = DateTime.fromMillisecondsSinceEpoch(row.position);
    final formats = MaterialLocalizations.of(context);
    return ListTile(
      leading: const Icon(Icons.history),
      title: Text(row.name),
      subtitle: Text(
        '$status · ${formats.formatShortDate(date)} ${formats.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
      ),
      trailing: {'pending', 'unknown', 'rejected'}.contains(row.state)
          ? PopupMenuButton<bool>(
              enabled: !_busy,
              onSelected: (retry) => _resolveReport(row, retry),
              itemBuilder: (_) => [
                PopupMenuItem(value: true, child: Text(l10n.parityRetryReport)),
                PopupMenuItem(
                  value: false,
                  child: Text(l10n.parityDismissReport),
                ),
              ],
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(navidromeAccountTitle(l10n, widget.view)),
        actions: [
          if (!_reports)
            IconButton(
              tooltip: _queue ? l10n.paritySaveQueue : l10n.add,
              icon: Icon(_queue ? Icons.cloud_upload_outlined : Icons.add),
              onPressed: _busy || (_queue && _queueRevision == null)
                  ? null
                  : () {
                      if (_queue) {
                        _saveQueue();
                      } else if (_bookmarks) {
                        _bookmark();
                      } else {
                        _editRadio();
                      }
                    },
            ),
          IconButton(
            tooltip: l10n.cloudRefresh,
            onPressed: _busy ? null : () => _reload(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<NavidromeAccountData>(
        future: _future,
        builder: (context, snapshot) => Swap(child: _body(context, snapshot)),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AsyncSnapshot<NavidromeAccountData> snapshot,
  ) {
    final l10n = context.l10n;
    if (snapshot.hasError &&
        snapshot.connectionState != ConnectionState.waiting) {
      return BroadcastFeedback(
        key: const ValueKey('error'),
        cloudError(context, snapshot.error),
        onRetry: () => _reload(_offset),
      );
    }
    final data = snapshot.data;
    if (data == null) {
      return const Center(
        key: ValueKey('loading'),
        child: CircularProgressIndicator(),
      );
    }
    return ListView.builder(
      key: const ValueKey('list'),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 12,
      ),
      itemCount: _rows.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: _head(context, data),
          );
        }
        if (index > _rows.length) {
          if (_bookmarks &&
              data.next != null &&
              data.next! > _offset &&
              snapshot.connectionState == ConnectionState.done) {
            return PageLoader(
              key: ValueKey(data.next),
              load: () => _reload(data.next!),
            );
          }
          return data.next == null ||
                  snapshot.connectionState == ConnectionState.waiting
              ? const SizedBox.shrink()
              : TextButton(
                  onPressed: () => _reload(data.next!),
                  child: Text(l10n.cloudLoadMore),
                );
        }
        final row = _rows[index - 1];
        if (_reports) return _reportRow(row, l10n);
        return ListTile(
          title: Text(row.song?.title ?? row.name),
          subtitle: row.comment.isEmpty ? null : Text(row.comment),
          leading: Icon(
            _radio
                ? Icons.radio
                : _bookmarks
                ? Icons.bookmark_outline
                : Icons.music_note,
          ),
          onTap: () {
            if (_radio) {
              _playRadio(row);
            } else if (_bookmarks) {
              _play(
                _rows,
                index - 1,
                Duration(milliseconds: row.position),
                next: data.next,
              );
            } else {
              _play(
                _rows,
                index - 1,
                index - 1 == data.index ? data.position : Duration.zero,
              );
            }
          },
          trailing: _queue
              ? null
              : PopupMenuButton<bool>(
                  enabled: !_busy,
                  onSelected: (delete) {
                    if (delete) {
                      _remove(row);
                    } else if (_radio) {
                      _editRadio(row);
                    } else {
                      _bookmark(row);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: false, child: Text(l10n.rename)),
                    PopupMenuItem(value: true, child: Text(l10n.remove)),
                  ],
                ),
        );
      },
    );
  }

  /// 列表顶部的忙碌条、空态或续播入口，三者之间淡入淡出。
  Widget _head(BuildContext context, NavidromeAccountData data) {
    final l10n = context.l10n;
    if (_busy) {
      return const LinearProgressIndicator(key: ValueKey('busy'));
    }
    if (_rows.isEmpty) {
      return BroadcastFeedback(
        key: const ValueKey('empty'),
        l10n.navidromeEmpty,
        icon: Icons.inbox_outlined,
      );
    }
    if (!_queue) {
      return const SizedBox(key: ValueKey('none'), width: double.infinity);
    }
    return ListTile(
      key: const ValueKey('resume'),
      leading: const Icon(Icons.play_arrow_rounded),
      title: Text(l10n.parityResumeQueue),
      onTap: () => _play(_rows, data.index, data.position),
    );
  }
}

Future<List<String>?> _edit(
  BuildContext context,
  String title,
  List<String> labels,
  List<String> initial,
) => showEchoDialog<List<String>>(
  context: context,
  builder: (context) {
    final values = [...initial];
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, label) in labels.indexed)
              TextFormField(
                initialValue: initial[i],
                decoration: InputDecoration(labelText: label),
                onChanged: (text) => values[i] = text,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            values.map((text) => text.trim()).toList(),
          ),
          child: Text(context.l10n.save),
        ),
      ],
    );
  },
);
