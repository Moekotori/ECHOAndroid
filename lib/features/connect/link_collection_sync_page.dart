import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import 'link_collection_download.dart';
import 'link_personal_sync_page.dart';
import 'remote_controller.dart';
import '../../design/echo_dialog.dart';

typedef _Json = Map<String, dynamic>;

class LinkCollectionSyncPage extends StatefulWidget {
  const LinkCollectionSyncPage({
    super.key,
    required this.session,
    required this.remote,
  });

  final CompanionSession session;
  final RemoteController remote;

  @override
  State<LinkCollectionSyncPage> createState() => _LinkCollectionSyncPageState();
}

class _LinkCollectionSyncPageState extends State<LinkCollectionSyncPage> {
  static const _local = EchoLocalSync();
  List<(_Json?, _Json?)> _collections = [];

  /// 读到的歌单列表错开淡入。
  final _reveal = AppendReveal();
  Object? _error;
  bool _busy = false;
  bool _legacy = false;
  bool _limitedPc = false;
  final _cancelDownloads = Completer<void>();

  LinkCollectionSync get _pc => widget.session.collectionSync;
  bool get _current =>
      mounted &&
      identical(widget.session, widget.remote.companion) &&
      widget.remote.connectedDevice != null;
  String get _peer =>
      widget.session.currentDevice?.id ?? widget.session.target.origin.origin;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelDownloads.complete();
    super.dispose();
  }

  Future<void> _load() => _run(() async {
    // Authenticate with the PC before reading personal phone data.
    final response = await _pc.collections(isCurrent: () => _current);
    final remote = _index(response);
    var legacy = false;
    if (widget.session.currentDevice?.capabilities['collectionSync'] != 2) {
      try {
        await _pc.snapshot('favorites');
      } on LinkException catch (error) {
        if (error.status == 404 || error.status == 501) {
          legacy = true;
        } else if (error.status != 413) {
          rethrow;
        }
      }
    }
    if (!_current) return;
    final local = <String, _Json>{};
    var offset = 0;
    while (_current) {
      final page = await _local.call('list', {'offset': offset, 'limit': 200});
      if (!_current) return;
      local.addAll(_index(page));
      final next = page['nextOffset'] as int?;
      if (next == null) break;
      if (next <= offset) {
        throw const FormatException('Invalid collection cursor');
      }
      offset = next;
    }
    if (!_current) return;
    setState(() {
      _legacy = legacy;
      _limitedPc = response['mayBeTruncated'] == true;
      if (_collections.isEmpty) _reveal.mark(0);
      _collections = [
        for (final key in {...local.keys, ...remote.keys})
          (local[key], remote[key]),
      ];
    });
  });

  Map<String, _Json> _index(_Json body) => {
    for (final row in (body['collections'] as List).cast<_Json>())
      row['key'] as String: row,
  };

  Future<void> _run(Future<void> Function() action) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (_current) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<_Json> _phoneSnapshot(String key) =>
      _local.call('snapshot', {'key': key});

  Future<void> _review(String key) =>
      _run(() async {
        final pc = await _pc.snapshot(key);
        if (!_current) return;
        final phone = await _phoneSnapshot(key);
        if (!_current) return;
        final plan = await _confirm(phone, pc);
        if (plan == null || !_current) return;
        if (plan['tooLarge'] == true) {
          throw const LinkException('Collection too large', status: 413);
        }
        if (!await _confirmDeletion(phone, pc, plan) || !_current) return;
        final download = plan['downloadMissing'] == true;
        String? downloadResult;
        if (download) {
          downloadResult = await _downloadMissing(
            plan['phone'] as _Json,
            pc,
            phone,
          );
          if (downloadResult == null || !_current) return;
        }
        final nowPc = await _pc.snapshot(key);
        if (!_current) return;
        final nowPhone = await _phoneSnapshot(key);
        if (nowPc['revision'] != pc['revision'] ||
            nowPhone['revision'] != phone['revision']) {
          throw const LinkException(
            'Collection changed after preview',
            status: 409,
          );
        }
        var matched = 0, missing = 0;
        var kept = plan['keptExisting'] == true;
        void add(_Json report) {
          matched += report['matched'] as int;
          missing += report['missing'] as int;
          kept |= report['keptExisting'] == true;
        }

        if (!_current) return;
        _Json? pcReport, phoneReport;
        if (plan['pcChanged'] == true) {
          pcReport = await _pc.replace(
            pc['revision'] as String,
            plan['pc'] as _Json,
          );
          add(pcReport);
        }
        if (!_current) return;
        if (plan['phoneChanged'] == true || download) {
          phoneReport = await _local.call('replace', {
            'expectedRevision': phone['revision'],
            'desired': plan['phone'],
            if (key != 'favorites') 'preserveOccurrences': true,
          });
          add(phoneReport);
          localCollectionChanges.value++;
        }
        if (!_current) return;
        final savedPc = await _pc.snapshot(key);
        if (!_current) return;
        final savedPhone = await _phoneSnapshot(key);
        if (!_current) return;
        if (!_confirmedState(pc, savedPc, plan['pc'] as _Json, pcReport) ||
            !_confirmedState(
              phone,
              savedPhone,
              plan['phone'] as _Json,
              phoneReport,
            )) {
          throw const LinkException(
            'Collection changed during sync',
            status: 409,
          );
        }
        await _local.call('remember', {
          'peer': _peer,
          'pc': savedPc,
          'phone': savedPhone,
          'expectedPcRevision': pcReport == null
              ? pc['revision']
              : pcReport['revision'] ?? savedPc['revision'],
          'expectedPhoneRevision': phoneReport == null
              ? phone['revision']
              : phoneReport['revision'] ?? savedPhone['revision'],
        });
        if (mounted && _current) {
          final l10n = context.l10n;
          final details = [?downloadResult, if (kept) l10n.linkSyncKept];
          showEchoToast(
            context,
            l10n.linkSyncResult(matched, missing),
            icon: details.isEmpty ? null : Icons.sync,
            detail: details.isEmpty ? null : details.join('\n'),
          );
        }
      }).then((_) {
        if (_current && _error == null) return _load();
      });

  // Record only states confirmed by the operation, never an unrelated edit from the last read.
  bool _confirmedState(
    _Json before,
    _Json saved,
    _Json desired,
    _Json? report,
  ) {
    if (saved['key'] != before['key']) return false;
    if (report == null) return saved['revision'] == before['revision'];
    final written = report['revision'] as String?;
    if (written != null && written.isNotEmpty) {
      return written == saved['revision'];
    }
    // Legacy PC: accept an unchanged retained state, or verify every ordered entry.
    if (report['keptExisting'] == true &&
        saved['revision'] == before['revision']) {
      return true;
    }
    if (saved['exists'] != desired['exists']) return false;
    if (saved['exists'] == false) return true;
    if (saved['name'] != desired['name']) return false;
    final actual = (saved['tracks'] as List).cast<_Json>();
    final planned = (desired['tracks'] as List).cast<_Json>();
    if (actual.length != planned.length) return false;
    for (var i = 0; i < actual.length; i++) {
      for (final field in ['title', 'artist', 'album']) {
        String normalized(_Json item) =>
            (item[field] as String? ?? '').trim().toLowerCase();
        if (normalized(actual[i]) != normalized(planned[i])) return false;
      }
      if (((actual[i]['durationMs'] as int) - (planned[i]['durationMs'] as int))
              .abs() >
          2000) {
        return false;
      }
    }
    return true;
  }

  bool _deletes(_Json before, _Json after) =>
      before['key'] != 'favorites' &&
      before['exists'] == true &&
      after['exists'] == false;

  Future<bool> _confirmDeletion(_Json phone, _Json pc, _Json plan) async {
    final l = context.l10n;
    final names = [
      if (_deletes(phone, plan['phone'] as _Json))
        "${l.thisPhone} · ${phone['name']}",
      if (_deletes(pc, plan['pc'] as _Json)) "${l.computer} · ${pc['name']}",
    ];
    if (names.isEmpty) return true;
    return await showEchoDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(l.libraryDeletePlaylist),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final name in names) Text(name),
                  Text(l.libraryDeletePlaylistDetail),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(l.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(l.libraryDeletePlaylist),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<String?> _downloadMissing(_Json desired, _Json pc, _Json phone) async {
    final library = LocalMusicLibrary.device;
    if (library == null) return null;
    final preview = await planCollectionDownload(
      session: widget.session,
      desired: (desired['tracks'] as List).cast<_Json>(),
      cancel: _cancelDownloads.future,
      isCurrent: () => _current,
    );
    if (!mounted || !_current) return null;
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.linkSyncDownloadMissing),
        content: SizedBox(
          width: 320,
          height: 220,
          child: ListView.builder(
            itemCount: preview.tracks.length + 1,
            itemBuilder: (context, index) => index == 0
                ? Text(
                    l10n.linkSyncDownloadSummary(
                      preview.tracks.length,
                      preview.unresolved,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      preview.tracks[index - 1].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.apply),
          ),
        ],
      ),
    );
    if (confirmed != true || !_current) return null;
    final key = pc['key'] as String;
    final currentPc = await _pc.snapshot(key);
    if (!_current) return null;
    final currentPhone = await _phoneSnapshot(key);
    if (!_current) return null;
    if (currentPc['revision'] != pc['revision'] ||
        currentPhone['revision'] != phone['revision']) {
      throw const LinkException(
        'Collection changed after preview',
        status: 409,
      );
    }
    var saved = 0;
    try {
      for (final track in preview.tracks) {
        if (!_current) return null;
        try {
          await widget.session.transfers.downloadToPhone(
            track.id,
            title: track.title,
            cancel: _cancelDownloads.future,
          );
          saved++;
        } on Exception {
          if (!_current) return null;
        }
      }
    } finally {
      if (saved > 0) {
        await indexCollectionDownloads(library);
      }
    }
    return l10n.linkSyncFilesSaved(saved, preview.tracks.length - saved);
  }

  Future<_Json?> _confirm(_Json phone, _Json pc) async {
    final input = {'peer': _peer, 'pc': pc, 'phone': phone};
    var plan = await _local.call('plan', input);
    if (!mounted || !_current) return null;
    String? choice;
    var planning = false;
    return showEchoDialog<_Json>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final l10n = context.l10n;
            return AlertDialog(
              title: Text(l10n.linkSyncPreview),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (plan['conflict'] == true) Text(l10n.linkSyncConflict),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: choice ?? 'auto',
                      items: [
                        DropdownMenuItem(
                          value: 'auto',
                          enabled: plan['conflict'] != true,
                          child: Text(l10n.linkSyncAutomatic),
                        ),
                        DropdownMenuItem(
                          value: 'Phone',
                          child: Text(l10n.linkSyncFromPhone),
                        ),
                        DropdownMenuItem(
                          value: 'Pc',
                          child: Text(l10n.linkSyncFromPc),
                        ),
                        DropdownMenuItem(
                          value: 'Merge',
                          child: Text(l10n.linkSyncMerge),
                        ),
                      ],
                      onChanged: planning
                          ? null
                          : (value) async {
                              if (value == null) return;
                              setDialogState(() => planning = true);
                              try {
                                final next = await _local.call('plan', {
                                  ...input,
                                  if (value != 'auto') 'choice': value,
                                });
                                if (!context.mounted) return;
                                setDialogState(() {
                                  choice = value == 'auto' ? null : value;
                                  plan = next;
                                });
                              } on Exception {
                                if (context.mounted) Navigator.pop(context);
                              } finally {
                                if (context.mounted) {
                                  setDialogState(() => planning = false);
                                }
                              }
                            },
                    ),
                    _previewRow(l10n.thisPhone, phone, plan['phone'] as _Json),
                    _previewRow(l10n.computer, pc, plan['pc'] as _Json),
                    if (plan['keptExisting'] == true) Text(l10n.linkSyncKept),
                    if (plan['tooLarge'] == true) Text(l10n.linkSyncTooLarge),
                    if (!_deletes(phone, plan['phone'] as _Json) &&
                        !_deletes(pc, plan['pc'] as _Json))
                      Text(l10n.linkSyncReviewHint),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                if (choice == 'Pc' &&
                    plan['tooLarge'] != true &&
                    pc['exists'] == true &&
                    pc['key'] != 'favorites' &&
                    widget.session.currentDevice?.canTransferSongs == true &&
                    widget.session.transfers.hasStorage &&
                    LocalMusicLibrary.device != null)
                  TextButton(
                    onPressed: planning
                        ? null
                        : () => Navigator.pop(context, {
                            ...plan,
                            'fromPc': true,
                            'downloadMissing': true,
                          }),
                    child: Text(l10n.linkSyncDownloadMissing),
                  ),
                FilledButton(
                  onPressed:
                      planning ||
                          plan['tooLarge'] == true ||
                          (plan['conflict'] == true && choice == null)
                      ? null
                      : () => Navigator.pop(context, {
                          ...plan,
                          'fromPc': choice == 'Pc',
                        }),
                  child: Text(l10n.apply),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _previewRow(String device, _Json before, _Json after) {
    final l10n = context.l10n;
    if (_deletes(before, after)) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text("$device · ${before['name']}"),
        subtitle: Text(
          l10n.libraryDeletePlaylist,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
    final title = (after['name'] as String).isEmpty
        ? device
        : '$device · ${after['name']}';
    final from = before['tracks'] as List;
    final to = after['tracks'] as List;
    final remaining = <(Object?, Object?, Object?, Object?), int>{};
    (Object?, Object?, Object?, Object?) key(_Json row) =>
        (row['title'], row['artist'], row['album'], row['durationMs']);
    for (final row in to.cast<_Json>()) {
      remaining.update(key(row), (n) => n + 1, ifAbsent: () => 1);
    }
    var removed = 0;
    for (final row in from.cast<_Json>()) {
      final id = key(row);
      final count = remaining[id] ?? 0;
      if (count == 0) {
        removed++;
      } else {
        remaining[id] = count - 1;
      }
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(l10n.linkSyncCounts(from.length, to.length, removed)),
    );
  }

  Future<void> _append(_Json collection, {required bool fromPc}) =>
      _run(() async {
        final count = collection['trackCount'] as int;
        if (count > 10000) {
          throw const LinkException('Collection too large', status: 413);
        }
        final batches = <_Json>[];
        int matched = 0, skipped = 0;
        Future<_Json> merge(_Json batch) =>
            fromPc ? _local.call('merge', batch) : _pc.merge(batch);
        for (var offset = 0; offset < count || offset == 0; offset += 200) {
          if (!_current) return;
          final page = await (fromPc
              ? _pc.tracks(collection['key'] as String, offset)
              : _local.call('tracks', {
                  'collection': collection,
                  'offset': offset,
                }));
          if (!_current) return;
          final batch = {
            'collection': collection,
            'tracks': page['tracks'],
            'preview': true,
          };
          final report = await merge(batch);
          matched += report['matched'] as int;
          skipped += report['skipped'] as int;
          batches.add(batch);
          // A page can contain fewer portable tracks than source rows.
          // The collection count and offset refer to the source rows.
        }
        if (!mounted || !_current) return;
        final l10n = context.l10n;
        final confirmed = await showEchoDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.linkSyncPreview),
            content: Text(l10n.linkSyncResult(matched, skipped)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.apply),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        matched = 0;
        skipped = 0;
        for (final batch in batches) {
          if (!_current) return;
          final report = await merge({...batch, 'preview': false});
          matched += report['matched'] as int;
          skipped += report['skipped'] as int;
        }
        if (fromPc) localCollectionChanges.value++;
        if (mounted && _current) {
          showEchoToast(context, l10n.linkSyncResult(matched, skipped));
        }
      }).then((_) {
        if (_current && _error == null) return _load();
      });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(l10n.linkCollectionSync),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: l10n.reload,
              onPressed: _current && !_busy ? _load : null,
            ),
          ],
        ),
        // 连接中断与列表之间淡入淡出。
        body: Swap(
          child: !_current
              ? Center(
                  key: const ValueKey('interrupted'),
                  child: Text(l10n.remoteConnectionInterrupted),
                )
              : ListView(
                  key: const ValueKey('list'),
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    BusyBar(busy: _busy),
                    ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(l10n.linkPersonalSync),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _busy
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => LinkPersonalSyncPage(
                                  remote: widget.remote,
                                  session: widget.session,
                                ),
                              ),
                            ),
                    ),
                    ExpandReveal(
                      open: _error != null,
                      child: ListTile(
                        title: Text(switch (_error) {
                          LinkException(status: 404 || 501) =>
                            l10n.linkSyncUnsupported,
                          LinkException(status: 409) => l10n.linkSyncChanged,
                          LinkException(status: 413) => l10n.linkSyncTooLarge,
                          _ => l10n.linkFailure,
                        }),
                      ),
                    ),
                    ExpandReveal(
                      open: _legacy,
                      child: ListTile(title: Text(l10n.linkSyncAppendOnly)),
                    ),
                    if (_limitedPc)
                      ListTile(title: Text(l10n.linkSyncOlderListLimit)),
                    for (final (i, (phone, pc)) in _collections.indexed)
                      _reveal.wrap(
                        i,
                        ListTile(
                          title: Text(
                            (phone ?? pc!)['favorites'] == true
                                ? l10n.libraryFavorites
                                : (phone ?? pc!)['name'] as String,
                          ),
                          subtitle: Text(
                            l10n.linkSyncDeviceCounts(
                              phone?['trackCount'] as int? ?? 0,
                              pc?['trackCount'] as int? ?? 0,
                            ),
                          ),
                          onTap: _busy || _legacy
                              ? null
                              : () => _review((phone ?? pc!)['key'] as String),
                          trailing: !_legacy
                              ? const Icon(Icons.chevron_right)
                              : PopupMenuButton<bool>(
                                  enabled: !_busy,
                                  onSelected: (fromPc) => _append(
                                    (fromPc ? pc : phone)!,
                                    fromPc: fromPc,
                                  ),
                                  itemBuilder: (_) => [
                                    if (phone != null)
                                      PopupMenuItem(
                                        value: false,
                                        child: Text(l10n.linkSyncFromPhone),
                                      ),
                                    if (pc != null)
                                      PopupMenuItem(
                                        value: true,
                                        child: Text(l10n.linkSyncFromPc),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}
