import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/empty_state.dart';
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
  int _page = 1;
  (String?, int?)? _version;
  (String?, int?) get _currentVersion {
    final state = widget.remote.connectedPlayback;
    return (state?.epoch, state?.queueRevision);
  }

  bool _busy = false;
  bool get _connected =>
      identical(widget.remote.companion, widget.session) &&
      widget.remote.connectedDevice != null;

  @override
  void initState() {
    super.initState();
    _version = _currentVersion;
    _queue = widget.session.queue();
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

  void _load(int page) => setState(() {
    _page = page;
    _queue = widget.session.queue(page: page);
  });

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
    setState(() => _busy = true);
    try {
      final state = await (moveTo != null
          ? widget.session.moveQueueItem(item.occurrenceId, moveTo)
          : remove
          ? widget.session.removeQueueItem(item.occurrenceId)
          : widget.session.playQueueItem(item.occurrenceId));
      if (mounted && _connected) {
        _version = (state.epoch, state.queueRevision);
        widget.remote.refresh();
        _load(page);
      }
      return true;
    } on Exception catch (error) {
      if (mounted) {
        if (_connected && error is LinkException && error.status == 409) {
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
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.playQueue),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: l10n.reload,
            onPressed: _busy || !_connected ? null : () => _load(_page),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.remote,
        builder: (context, _) {
          if (!_connected) {
            return Center(child: Text(l10n.remoteConnectionInterrupted));
          }
          final device = widget.remote.connectedDevice!;
          return FutureBuilder<LinkQueuePage>(
            future: _queue,
            builder: (context, snapshot) =>
                Swap(child: _body(context, snapshot, device)),
          );
        },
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
          children: [
            for (final item in page.items)
              // 左滑移除：PC 确认后整页刷新，行由 AnimatedRows 收起；失败滑回原位。
              SwipeRemove(
                key: ValueKey(item.occurrenceId),
                id: item.occurrenceId,
                label: l10n.removeFromPlayQueue,
                enabled: canRemove && !disabled,
                onRemove: () => _change(
                  item,
                  remove: true,
                  page: page.items.length == 1 && page.page > 1
                      ? page.page - 1
                      : page.page,
                ),
                child: ListTile(
                  selected:
                      (widget.remote.playback?.currentQueueId ??
                          page.currentOccurrenceId) ==
                      item.occurrenceId,
                  leading: Text('${item.index + 1}'),
                  title: Text(item.title),
                  subtitle: Text(l10n.pcArtist(item.artist)),
                  onTap:
                      disabled ||
                          !device.supportsPlaybackAction('playQueueItem')
                      ? null
                      : () => _change(item, remove: false, page: page.page),
                  trailing: canMove || canRemove
                      ? PopupMenuButton<int>(
                          enabled: !disabled,
                          onSelected: (target) => _change(
                            item,
                            remove: target == -1,
                            moveTo: target == -1 ? null : target,
                            page:
                                target == -1 &&
                                    page.items.length == 1 &&
                                    page.page > 1
                                ? page.page - 1
                                : page.page,
                          ),
                          itemBuilder: (_) => [
                            if (canMove && page.total > 1) ...[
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
                            ],
                            if (canRemove)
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
