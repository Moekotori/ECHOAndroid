import 'dart:async';

import 'package:flutter/services.dart';
import 'device_scan_rules.dart';
import 'directory_playlists_page.dart';
import 'directory_scan_result.dart';
import 'scan_status.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/settings_controller.dart';
import '../../design/empty_state.dart';
import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';

class DeviceFoldersPage extends StatefulWidget {
  const DeviceFoldersPage({
    super.key,
    required this.library,
    this.settings = const LocalImportSettings(),
  });
  final LocalImportSettings settings;
  final LocalMusicLibrary library;

  @override
  State<DeviceFoldersPage> createState() => _DeviceFoldersPageState();
}

class _DeviceFoldersPageState extends State<DeviceFoldersPage> {
  late Future<List<LocalMusicFolder>> _folders = widget.library.folders();
  late final StreamSubscription<LocalScanSnapshot> _progress;
  LocalScanSnapshot? _scan;
  bool _busy = false;
  late final AppLifecycleListener _lifecycle;
  LocalScanSnapshot? _lastManual;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshFolders);
    _progress = widget.library.scanProgress.listen((scan) {
      if (!mounted) return;
      setState(() {
        _scan = scan;
        if (!scan.automatic && scan.isFinished) _lastManual = scan;
        if (scan.isFinished) _folders = widget.library.folders();
      });
    }, onError: (Object _) {});
    unawaited(_restoreScan());
  }

  Future<void> _restoreScan() async {
    try {
      final scan = await widget.library.latestScan();
      if (mounted && _scan == null) {
        setState(() {
          _scan = scan;
          if (!scan.automatic && scan.isFinished) _lastManual = scan;
        });
      }
      if (mounted && _lastManual == null) {
        final last = await widget.library.lastManualScan();
        if (mounted && _lastManual == null && last != null) {
          setState(() => _lastManual = last);
        }
      }
    } on Exception {
      /* Later progress events still update the page. */
    }
  }

  Future<void> _refreshFolders() async {
    if (!mounted) return;
    final next = widget.library.folders();
    setState(() => _folders = next);
    try {
      await next;
    } on Exception {
      // FutureBuilder supplies the retry action.
    }
  }

  Future<void> _rescan(LocalMusicFolder folder, {bool reread = false}) =>
      _run(() async {
        await widget.library.startScan(
          folderId: folder.id,
          forceMetadataRead: reread,
        );
      });

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on PlatformException catch (error) {
      if (mounted) {
        final l = context.l10n;
        showEchoToast(context, switch (error.code) {
          'wrongFolder' => l.libraryFolderChooseSame,
          'folderLimit' => l.scanFolderLimit,
          'unsupportedFolder' => l.scanInvalidFolder,
          'folderPermission' => l.libraryFolderNoAccess,
          _ => l.libraryActionFailed,
        });
      }
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _folders = widget.library.folders();
        });
      }
    }
  }

  Future<void> _choose([LocalMusicFolder? expected]) => _run(() async {
    if (expected != null) {
      showEchoToast(context, context.l10n.libraryFolderChooseSame);
    }
    final chosen = await widget.settings.select(expected?.id);
    if (chosen == null || !mounted) return;
    final rules = expected != null
        ? chosen.rules
        : await editFolderRules(context, chosen.location, chosen.rules);
    if (rules == null || !mounted) return;
    await widget.settings.confirm(chosen.token, rules);
    await widget.library.startScan(folderId: chosen.id);
  });

  Future<void> _edit(LocalMusicFolder folder) => _run(() async {
    final rules = await editFolderRules(
      context,
      folder.location ?? folder.id,
      folder.rules,
    );
    if (rules == null || !mounted) return;
    await widget.settings.update(folder.id, rules);
    if (folder.hasAccess && folder.storageAvailable) {
      await widget.library.startScan(folderId: folder.id);
    }
  });

  Future<void> _remove(LocalMusicFolder folder) async {
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(folder.name),
        content: Text(
          [?folder.location, l10n.removeFolderKeepsFiles].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(() => widget.library.forgetFolder(folder.id));
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_progress.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final watching =
        context
            .dependOnInheritedWidgetOfExactType<SettingsScope>()
            ?.notifier
            ?.flag('watchFolders') ??
        true;
    final scanning = _scan?.isScanning == true && _scan?.automatic != true;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.libraryFolderManage)),
      body: FutureBuilder<List<LocalMusicFolder>>(
        future: _folders,
        builder: (context, snapshot) {
          final folders = snapshot.data ?? const <LocalMusicFolder>[];
          final resultFolder = folders
              .where((f) => f.id == _lastManual?.folderId)
              .firstOrNull;
          final activeFolder = folders
              .where((f) => f.id == _scan?.folderId)
              .firstOrNull;
          return RefreshIndicator(
            onRefresh: _refreshFolders,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                10,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton(
                    onPressed: _busy || scanning ? null : _choose,
                    child: Text(l10n.chooseFolder),
                  ),
                ),
                ListTile(
                  title: Text(l10n.scanRulesTitle),
                  leading: const Icon(Icons.tune),
                  enabled: !_busy && !scanning,
                  onTap: () => openScanRules(context, widget.settings),
                ),
                ListTile(
                  title: Text(l10n.scanDiscover),
                  leading: const Icon(Icons.playlist_add),
                  enabled: !_busy && !scanning,
                  onTap: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          DirectoryPlaylistsPage(settings: widget.settings),
                    ),
                  ),
                ),
                Swap(
                  resize: true,
                  alignment: Alignment.topCenter,
                  child: _scanStatus(
                    context,
                    scanning: scanning,
                    folders: folders,
                    resultFolder: resultFolder,
                    activeFolder: activeFolder,
                  ),
                ),
                Swap(
                  resize: true,
                  alignment: Alignment.topCenter,
                  child: snapshot.hasError
                      ? TextButton(
                          key: const ValueKey('error'),
                          onPressed: () => _run(() async {}),
                          child: Text(l10n.retry),
                        )
                      : !snapshot.hasData
                      ? const LinearProgressIndicator(key: ValueKey('loading'))
                      : snapshot.data!.isEmpty
                      ? EchoEmptyState(
                          key: const ValueKey('empty'),
                          dense: true,
                          title: l10n.libraryFolderEmpty,
                          detail: l10n.libraryFoldersHint,
                        )
                      : const SizedBox(
                          key: ValueKey('ok'),
                          width: double.infinity,
                        ),
                ),
                AnimatedRows(
                  children: [
                    for (final folder in folders)
                      KeyedSubtree(
                        key: ValueKey(folder.id),
                        child: _folderRow(
                          context,
                          folder,
                          watching: watching,
                          scanning: scanning,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _scanStatus(
    BuildContext context, {
    required bool scanning,
    required List<LocalMusicFolder> folders,
    required LocalMusicFolder? resultFolder,
    required LocalMusicFolder? activeFolder,
  }) {
    final l10n = context.l10n;
    if (scanning) {
      final scan = _scan!;
      final id = scan.id;
      return ListTile(
        key: const ValueKey('scanning'),
        title: Text(scanProgressLabel(l10n, scan)),
        subtitle: Text(
          [?activeFolder?.location, ?_scan?.currentTitle].join('\n'),
        ),
        trailing: TextButton(
          onPressed: _busy || id == null
              ? null
              : () => _run(() async {
                  if (_scan?.id == id && _scan?.isScanning == true) {
                    await widget.library.cancelScan(id);
                  }
                }),
          child: Text(l10n.cancel),
        ),
      );
    }
    if (_lastManual == null) {
      return const SizedBox(key: ValueKey('idle'), width: double.infinity);
    }
    final result = _lastManual!;
    return DirectoryScanResult(
      key: ValueKey(result.id ?? 'result'),
      scan: result,
      folder: resultFolder,
      folders: folders,
      onFolderAction: _busy
          ? null
          : (folder, restore) => restore ? _choose(folder) : _rescan(folder),
      onRetry: _busy || resultFolder == null
          ? null
          : () => _rescan(resultFolder),
      onRestore: _busy || resultFolder == null
          ? null
          : () => _choose(resultFolder),
      onRules: _busy ? null : () => openScanRules(context, widget.settings),
    );
  }

  Widget _folderRow(
    BuildContext context,
    LocalMusicFolder folder, {
    required bool watching,
    required bool scanning,
  }) {
    final l10n = context.l10n;
    return ListTile(
      leading: const Icon(Icons.folder_outlined),
      title: Text(folder.name),
      subtitle: Text(
        [
          ?folder.location,
          if (!folder.storageAvailable)
            l10n.folderOffline
          else if (!folder.hasAccess)
            l10n.libraryFolderNoAccess
          else if (folder.lastAttemptFailed)
            l10n.libraryFolderLastScanFailed,
          [
            watching && folder.rules.watch
                ? l10n.folderWatchOn
                : l10n.folderWatchOff,
            if (folder.lastScanAt case final date?)
              MaterialLocalizations.of(context).formatShortDate(date),
          ].join(' · '),
        ].join('\n'),
      ),
      trailing: PopupMenuButton<String>(
        enabled: !_busy && !scanning,
        onSelected: (action) {
          if (action == 'remove') {
            unawaited(_remove(folder));
          } else if (action == 'rules') {
            unawaited(_edit(folder));
          } else if (folder.storageAvailable && !folder.hasAccess) {
            unawaited(_choose(folder));
          } else {
            unawaited(_rescan(folder, reread: action == 'reread'));
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'scan',
            child: Text(
              folder.hasAccess || !folder.storageAvailable
                  ? l10n.rescan
                  : l10n.libraryFolderRestore,
            ),
          ),
          if (folder.hasAccess && folder.storageAvailable)
            PopupMenuItem(value: 'reread', child: Text(l10n.scanReread)),
          PopupMenuItem(value: 'rules', child: Text(l10n.scanFolderRules)),
          PopupMenuItem(value: 'remove', child: Text(l10n.remove)),
        ],
      ),
    );
  }
}
