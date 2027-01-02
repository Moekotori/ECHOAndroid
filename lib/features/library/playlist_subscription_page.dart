import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_scaffold.dart';
import 'playlist_history.dart';
import 'playlist_subscription_sync.dart';
import 'subscription_feeds.dart';

Future<void> openPlaylistSubscriptions(
  BuildContext context,
  String id,
  String title,
) async {
  final sync = context.getInheritedWidgetOfExactType<SubscriptionScope>()?.sync;
  if (sync == null) {
    showEchoToast(context, context.l10n.libraryActionFailed);
    return;
  }
  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => _Subscriptions(sync, id, title)),
  );
}

IconData _icon(SubscriptionKind kind) => switch (kind) {
  SubscriptionKind.folder => Icons.folder_outlined,
  SubscriptionKind.pc => Icons.computer_rounded,
  SubscriptionKind.plugin => Icons.extension_outlined,
  SubscriptionKind.navidrome => Icons.cloud_outlined,
};

class _Subscriptions extends StatefulWidget {
  const _Subscriptions(this.sync, this.id, this.title);
  final PlaylistSubscriptionSync sync;
  final String id, title;
  @override
  State<_Subscriptions> createState() => _SubscriptionsState();
}

class _SubscriptionsState extends State<_Subscriptions> {
  PlaylistSubscriptionSync get sync => widget.sync;
  List<PlaylistSubscription>? rows;
  bool busy = false, failed = false;
  int request = 0;

  @override
  void initState() {
    super.initState();
    sync.addListener(_onSync);
    _load();
  }

  @override
  void dispose() {
    sync.removeListener(_onSync);
    super.dispose();
  }

  void _onSync() {
    if (!sync.running) unawaited(_load());
  }

  Future<void> _load() async {
    final epoch = ++request;
    try {
      final result = await sync.store.list(widget.id);
      if (mounted && epoch == request) {
        setState(() {
          rows = result;
          failed = false;
        });
      }
    } on Exception {
      if (mounted && epoch == request) setState(() => failed = true);
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    if (busy || sync.running) return;
    setState(() => busy = true);
    try {
      await action();
    } on Exception catch (e) {
      if (mounted) showEchoToast(context, playlistFailure(context.l10n, e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await _load();
      }
    }
  }

  Future<void> _add() async {
    final l = context.l10n;
    final accounts = await sync.feeds.accounts(l.subFolder);
    if (!mounted) return;
    final account = await showActionSheet<SubscriptionAccount>(
      context,
      title: l.subAdd,
      rows: [for (final a in accounts) (a, _icon(a.kind), a.name)],
    );
    if (!mounted || account == null) return;
    final source = await Navigator.push<SubscriptionSource>(
      context,
      MaterialPageRoute(builder: (_) => _ChooseSource(sync.feeds, account)),
    );
    if (!mounted || source == null) return;
    var automatic = true;
    final ok = await showEchoDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(source.label),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l.subHint),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.subAuto),
                subtitle: Text(l.subAutoInfo),
                value: automatic,
                onChanged: (v) => update(() => automatic = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.subAdd),
            ),
          ],
        ),
      ),
    );
    if (!mounted || ok != true) return;
    final result = await sync.store.add(
      widget.id,
      source,
      automatic: automatic,
    );
    if (!mounted) return;
    setState(() => rows = result);
    final row = result.firstWhere(
      (r) =>
          r.source.kind == source.kind &&
          r.source.account == source.account &&
          r.source.id == source.id,
    );
    await sync.sync(playlistId: widget.id, key: row.key);
  }

  Future<void> _detach(PlaylistSubscription row) async {
    final l = context.l10n;
    if (await showEchoDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(l.subDetach),
                content: Text('${row.source.label}\n\n${l.subDetachInfo}'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l.cancel),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(l.subDetach),
                  ),
                ],
              ),
            ) ==
            true &&
        mounted) {
      await sync.store.detach(row);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        final enabled = !busy && !sync.running;
        return Material(
          type: MaterialType.transparency,
          child: LargeTitleScaffold(
            title: l.playlistSubscriptions,
            onBack: () => Navigator.maybePop(context),
            slivers: [
              SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      widget.title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  hint(l.subHint),
                  if (failed)
                    TextButton(onPressed: _load, child: Text(l.retry))
                  else if (rows == null || busy || sync.running)
                    const LinearProgressIndicator(),
                  if (rows != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Wrap(
                        spacing: 10,
                        children: [
                          FilledButton.icon(
                            onPressed: enabled ? () => _change(_add) : null,
                            icon: const Icon(Icons.add_rounded),
                            label: Text(l.subAdd),
                          ),
                          if (rows!.isNotEmpty)
                            OutlinedButton(
                              onPressed: enabled
                                  ? () => _change(
                                      () => sync.sync(playlistId: widget.id),
                                    )
                                  : null,
                              child: Text(l.subRun),
                            ),
                        ],
                      ),
                    ),
                  if (rows?.isEmpty == true) hint(l.subOrigins),
                  if (sync.running && sync.target == widget.id)
                    ListTile(
                      title: Text(
                        sync.total == null
                            ? l.trackCount(sync.loaded)
                            : l.careProgress(sync.loaded, sync.total!),
                      ),
                      trailing: TextButton(
                        onPressed: sync.cancelled ? null : sync.cancel,
                        child: Text(l.cancel),
                      ),
                    ),
                  for (final row in rows ?? const <PlaylistSubscription>[]) ...[
                    const Divider(),
                    ListTile(
                      leading: Icon(_icon(row.source.kind)),
                      title: Text(row.source.label),
                      subtitle: Text(
                        [
                          switch (row.status) {
                            'new' => l.subWaiting,
                            'partial' => l.subIncomplete,
                            'unavailable' => l.subUnavailable,
                            'unchanged' => l.subUnchanged,
                            _ => l.careSaved,
                          },
                          if (row.lastRun > 0) ...[
                            DateTime.fromMillisecondsSinceEpoch(
                              row.lastRun,
                            ).toLocal().toString().substring(0, 16),
                            if (row.status != 'unavailable')
                              l.subResult(
                                row.added,
                                row.removed,
                                row.missed,
                                row.kept,
                              ),
                          ],
                        ].join('\n'),
                      ),
                    ),
                    SwitchListTile(
                      title: Text(l.subAuto),
                      value: row.automatic,
                      onChanged: enabled
                          ? (v) => _change(() async {
                              await sync.store.automatic(row, v);
                            })
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Wrap(
                        spacing: 8,
                        alignment: WrapAlignment.end,
                        children: [
                          TextButton(
                            onPressed: enabled
                                ? () => _change(() => _detach(row))
                                : null,
                            child: Text(l.subDetach),
                          ),
                          TextButton(
                            onPressed: enabled
                                ? () => _change(
                                    () => sync.sync(
                                      playlistId: widget.id,
                                      key: row.key,
                                    ),
                                  )
                                : null,
                            child: Text(l.subRun),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (rows?.isNotEmpty == true) ...[
                    hint(l.subAutoInfo),
                    ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text(l.playlistHistory),
                      subtitle: Text(l.subHistory),
                      onTap: enabled
                          ? () async {
                              await Navigator.push<void>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PlaylistHistoryPage(),
                                ),
                              );
                              if (mounted) await _load();
                            }
                          : null,
                    ),
                  ],
                  const SizedBox(height: 60),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ChooseSource extends StatefulWidget {
  const _ChooseSource(this.feeds, this.account);
  final SubscriptionFeeds feeds;
  final SubscriptionAccount account;
  @override
  State<_ChooseSource> createState() => _ChooseState();
}

class _ChooseState extends State<_ChooseSource> {
  final items = <SubscriptionSource>[];
  final search = TextEditingController();
  String query = '';
  int? next = 0;
  Completer<void>? abort;
  bool busy = false, failed = false;
  @override
  void initState() {
    super.initState();
    _load(0);
  }

  @override
  void dispose() {
    search.dispose();
    abort?.complete();
    super.dispose();
  }

  Future<void> _load(int cursor) async {
    abort?.complete();
    final signal = Completer<void>();
    abort = signal;
    setState(() {
      if (cursor == 0) {
        items.clear();
        query = search.text.trim();
      }
      busy = true;
      failed = false;
    });
    try {
      final result = await widget.feeds.choices(
        widget.account,
        cursor,
        query,
        abort: signal.future,
      );
      if (!mounted || signal.isCompleted) return;
      items.addAll(result.rows);
      final following = result.next;
      next = following != null && following > cursor && items.length < 10000
          ? following
          : null;
    } on Exception {
      if (mounted && !signal.isCompleted) failed = true;
    } finally {
      if (mounted && !signal.isCompleted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Material(
      type: MaterialType.transparency,
      child: LargeTitleScaffold(
        title: widget.account.name,
        onBack: () => Navigator.maybePop(context),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                textInputAction: TextInputAction.search,
                controller: search,
                onSubmitted: (_) => _load(0),
                maxLength: 200,
                decoration: InputDecoration(
                  hintText: l.search,
                  counterText: '',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.search),
                    onPressed: () => _load(0),
                  ),
                ),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) => ListTile(
              leading: Icon(_icon(items[i].kind)),
              title: Text(items[i].label),
              onTap: () => Navigator.pop(context, items[i]),
            ),
          ),
          SliverToBoxAdapter(
            child: Column(
              children: [
                if (busy)
                  const LinearProgressIndicator()
                else if (failed)
                  TextButton(
                    onPressed: () => _load(next ?? 0),
                    child: Text(l.retry),
                  )
                else ...[
                  if (items.isEmpty) Text(l.subNothing),
                  if (next != null)
                    TextButton(
                      onPressed: () => _load(next!),
                      child: Text(l.nextPage),
                    ),
                ],
                const SizedBox(height: 72),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
