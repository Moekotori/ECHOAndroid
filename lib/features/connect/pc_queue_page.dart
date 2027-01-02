import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/empty_state.dart';
import '../../design/echo_dialog.dart';
import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../design/swipe_remove.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'remote_controller.dart';

class PcQueuePage extends StatefulWidget {
  const PcQueuePage({super.key, required this.remote, required this.session});
  final RemoteController remote;
  final CompanionSession session;

  @override
  State<PcQueuePage> createState() => _PcQueuePageState();
}

class _PcQueuePageState extends State<PcQueuePage> {
  late Future<LinkQueuePage> _queue;
  late final Object _target;
  GlobalKey? _selected;
  int _generation = 0;
  int _page = 1;
  (String?, int?, String?)? _version;
  (String?, int?, String?) get _currentVersion {
    final state = widget.remote.connectedPlayback;
    return (state?.epoch, state?.queueRevision, state?.currentQueueId);
  }

  bool _busy = false;
  bool get _connected =>
      identical(widget.remote.companion, widget.session) &&
      widget.remote.sessionKey == _target &&
      widget.remote.connectedDevice != null;

  @override
  void initState() {
    super.initState();
    _target = widget.remote.sessionKey;
    _version = _currentVersion;
    _queue = _read(1, locate: true);
    widget.remote.addListener(_syncQueue);
  }

  @override
  void dispose() {
    widget.remote.removeListener(_syncQueue);
    super.dispose();
  }

  void _syncQueue() {
    final version = _currentVersion;
    if (!_connected || _busy || version == _version) return;
    _version = version;
    _load(_page);
  }

  Future<LinkQueuePage> _read(int page, {bool locate = false}) async {
    final generation = ++_generation;
    bool current() => mounted && _connected && generation == _generation;
    var result = await widget.session.queue(page: page);
    if (!current()) return result;
    final selectedPage = result.currentPage;
    if (locate && selectedPage != null && selectedPage != result.page) {
      result = await widget.session.queue(page: selectedPage);
      if (!current()) return result;
    }
    _page = result.page;
    _selected = null;
    if (locate && result.currentPage != null) {
      final selected = _selected = GlobalKey();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!current()) return;
        final row = selected.currentContext;
        if (row != null) Scrollable.ensureVisible(row, alignment: .5);
      });
    }
    return result;
  }

  void _load(int page, {bool locate = false}) => setState(() {
    _queue = _read(page, locate: locate);
  });

  Future<void> _randomQueue() async {
    final l10n = context.l10n;
    final version = _currentVersion;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.pcRandomQueue),
        content: Text(l10n.pcRandomConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.pcRandomQueue),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !_connected) return;
    if (version != _currentVersion) {
      showEchoToast(context, l10n.queueChanged);
      return;
    }
    await _submit(widget.session.randomQueue, 1, locate: true);
  }

  /// 返回 PC 是否接受了这次改动；左滑移除据此决定行滑走还是滑回。
  Future<bool> _change(
    LinkQueueItem item, {
    required bool remove,
    required int page,
    int? moveTo,
  }) async {
    final device = widget.remote.connectedDevice;
    final action = moveTo != null
        ? 'moveQueueItem'
        : remove
        ? 'removeQueueItem'
        : 'playQueueItem';
    if (_busy ||
        !_connected ||
        device?.supportsPlaybackAction(action) != true) {
      return false;
    }
    return _submit(
      () => moveTo != null
          ? widget.session.moveQueueItem(item.occurrenceId, moveTo)
          : remove
          ? widget.session.removeQueueItem(item.occurrenceId)
          : widget.session.playQueueItem(item.occurrenceId),
      page,
    );
  }

  Future<bool> _submit(
    Future<RemotePlayback> Function() send,
    int page, {
    bool locate = false,
  }) async {
    if (_busy || !_connected) return false;
    setState(() => _busy = true);
    try {
      final state = await send();
      if (mounted && _connected) {
        _version = (state.epoch, state.queueRevision, state.currentQueueId);
        widget.remote.refresh();
        _load(page, locate: locate);
      }
      return true;
    } on Exception catch (error) {
      if (mounted && _connected) {
        if (error is LinkException && error.status == 409) {
          _load(_page);
          showEchoToast(context, context.l10n.queueChanged);
        } else {
          showEchoToast(context, context.l10n.linkFailure);
        }
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) => FutureBuilder<LinkQueuePage>(
        future: _queue,
        builder: (context, snapshot) => Scaffold(
          appBar: AppBar(
            title: Text(l10n.playQueue),
            actions: [
              if (_connected && widget.remote.connectedDevice!.canRandomQueue)
                IconButton(
                  icon: const Icon(Icons.casino_outlined),
                  tooltip: l10n.pcRandomQueue,
                  onPressed: _busy ? null : _randomQueue,
                ),
              if (_connected && snapshot.data?.currentPage != null)
                IconButton(
                  icon: const Icon(Icons.my_location_rounded),
                  tooltip: l10n.locateNowPlaying,
                  onPressed: _busy
                      ? null
                      : () => _load(snapshot.data!.currentPage!, locate: true),
                ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: l10n.reload,
                onPressed: _busy || !_connected ? null : () => _load(_page),
              ),
            ],
          ),
          body: !_connected
              ? Center(child: Text(l10n.remoteConnectionInterrupted))
              : Swap(
                  child: _body(
                    context,
                    snapshot,
                    widget.remote.connectedDevice!,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AsyncSnapshot<LinkQueuePage> snapshot,
    LinkDevice device,
  ) {
    final l10n = context.l10n;
    if (snapshot.hasError) {
      return Center(
        key: const ValueKey('error'),
        child: TextButton(
          onPressed: () => _load(_page),
          child: Text(l10n.retry),
        ),
      );
    }
    final page = snapshot.data;
    if (page == null) {
      return const Center(
        key: ValueKey('loading'),
        child: CircularProgressIndicator(),
      );
    }
    final disabled = _busy || snapshot.connectionState != ConnectionState.done;
    final canMove = device.supportsPlaybackAction('moveQueueItem');
    final canRemove = device.supportsPlaybackAction('removeQueueItem');
    final current =
        widget.remote.playback?.currentQueueId ?? page.currentOccurrenceId;
    final generation = _generation;
    return ListView(
      key: const ValueKey('list'),
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      children: [
        Swap(
          resize: true,
          child: page.items.isEmpty
              ? EchoEmptyState(
                  key: const ValueKey('empty'),
                  icon: Icons.queue_music_rounded,
                  title: l10n.pcQueueEmptyTitle,
                )
              : const SizedBox(key: ValueKey('rows'), width: double.infinity),
        ),
        AnimatedRows(
          key: ValueKey(page.page),
          children: [
            for (final item in page.items)
              // 左滑移除：PC 确认后整页刷新，行由 AnimatedRows 收起；失败滑回原位。
              SwipeRemove(
                key: ValueKey(item.occurrenceId),
                id: item.occurrenceId,
                label: l10n.removeFromPlayQueue,
                enabled: canRemove && !disabled && item.occurrenceId != current,
                onRemove: () => _change(
                  item,
                  remove: true,
                  page: page.items.length == 1 && page.page > 1
                      ? page.page - 1
                      : page.page,
                ),
                child: ListTile(
                  key: item.occurrenceId == page.currentOccurrenceId
                      ? _selected
                      : null,
                  selected: current == item.occurrenceId,
                  leading: Text('${item.index + 1}'),
                  title: Text(item.title),
                  subtitle: Text(l10n.pcArtist(item.artist)),
                  onTap:
                      disabled ||
                          current == item.occurrenceId ||
                          !device.supportsPlaybackAction('playQueueItem')
                      ? null
                      : () => _change(item, remove: false, page: page.page),
                  trailing:
                      canMove && page.total > 1 ||
                          canRemove && current != item.occurrenceId
                      ? PopupMenuButton<int>(
                          enabled: !disabled,
                          onSelected: (target) {
                            if (!mounted || generation != _generation) return;
                            _change(
                              item,
                              remove: target == -1,
                              moveTo: target == -1 ? null : target,
                              page:
                                  target == -1 &&
                                      page.items.length == 1 &&
                                      page.page > 1
                                  ? page.page - 1
                                  : page.page,
                            );
                          },
                          itemBuilder: (_) => [
                            if (canMove && page.total > 1) ...[
                              if (page.nextPosition(item.index)
                                  case final next?)
                                PopupMenuItem(
                                  value: next,
                                  enabled: next != item.index,
                                  child: Text(l10n.playNext),
                                ),
                              PopupMenuItem(
                                value: item.index - 1,
                                enabled: item.index > 0,
                                child: Text(l10n.linkQueueMoveUp),
                              ),
                              PopupMenuItem(
                                value: item.index + 1,
                                enabled: item.index + 1 < page.total,
                                child: Text(l10n.linkQueueMoveDown),
                              ),
                              PopupMenuItem(
                                value: page.total - 1,
                                enabled: item.index < page.total - 1,
                                child: Text(l10n.pcQueueLast),
                              ),
                            ],
                            if (canRemove && current != item.occurrenceId)
                              PopupMenuItem(
                                value: -1,
                                child: Text(l10n.removeFromPlayQueue),
                              ),
                          ],
                        )
                      : null,
                ),
              ),
          ],
        ),
        if (page.page > 1 || page.page * page.pageSize < page.total)
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              if (page.page > 1)
                TextButton(
                  onPressed: _busy ? null : () => _load(page.page - 1),
                  child: Text(l10n.previousPage),
                ),
              if (page.page * page.pageSize < page.total)
                TextButton(
                  onPressed: _busy ? null : () => _load(page.page + 1),
                  child: Text(l10n.nextPage),
                ),
            ],
          ),
      ],
    );
  }
}
