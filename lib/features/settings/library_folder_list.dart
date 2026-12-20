import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/presence.dart';
import '../../design/press_highlight.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/device_scan_rules.dart';
import '../library/library_overview_source.dart';
import '../library/scan_status.dart';
import 'settings_rows.dart';
import 'settings_section.dart';

/// 设置「曲库」里的音乐目录：每个目录一行，点开是重新扫描、重读标签、目录规则和移除；
/// 末行「添加文件夹」选目录后登记并扫描。
class LibraryFolderList extends StatefulWidget {
  const LibraryFolderList({super.key});

  @override
  State<LibraryFolderList> createState() => _LibraryFolderListState();
}

class _LibraryFolderListState extends State<LibraryFolderList> {
  LibraryOverviewSource? _source;
  StreamSubscription<LocalScanSnapshot>? _progress;
  List<LocalMusicFolder>? _folders;
  LocalScanSnapshot? _scan;
  bool _busy = false;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = LibraryOverviewScope.maybeOf(context);
    if (identical(source, _source)) return;
    _source?.removeListener(_reload);
    _progress?.cancel();
    _source = source;
    _scan = null;
    _folders = null;
    if (source == null) return;
    source.addListener(_reload);
    _progress = source.scanProgress.listen((scan) {
      if (!mounted || !identical(source, _source)) return;
      setState(() => _scan = scan);
      if (scan.isFinished) _reload();
    }, onError: (Object _) {});
    unawaited(_restoreScan(source));
    _reload();
  }

  Future<void> _restoreScan(LibraryOverviewSource source) async {
    try {
      final scan = await source.latestScan();
      if (mounted && identical(_source, source) && _scan == null) {
        setState(() => _scan = scan);
      }
    } on Exception {
      // Subsequent events can still update the folder.
    }
  }

  Future<void> _reload() async {
    final source = _source;
    if (source == null) return;
    final request = ++_request;
    try {
      final folders = await source.folders();
      if (mounted && request == _request && identical(source, _source)) {
        setState(() => _folders = folders);
      }
    } on Exception {
      if (mounted &&
          request == _request &&
          identical(source, _source) &&
          _folders == null) {
        setState(() => _folders = const []);
      }
    }
  }

  @override
  void dispose() {
    _source?.removeListener(_reload);
    _progress?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(LibraryOverviewSource) action) async {
    final source = _source;
    final l10n = context.l10n;
    if (source == null) {
      showEchoToast(context, l10n.libraryRepairNeedsDevice);
      return;
    }
    if (_busy || _manualScan) return;
    setState(() => _busy = true);
    try {
      await action(source);
    } on PlatformException catch (error) {
      if (mounted) {
        showEchoToast(context, switch (error.code) {
          'wrongFolder' => l10n.libraryFolderChooseSame,
          'folderLimit' => l10n.scanFolderLimit,
          'unsupportedFolder' => l10n.scanInvalidFolder,
          'folderPermission' => l10n.libraryFolderNoAccess,
          _ => l10n.libraryActionFailed,
        });
      }
    } on Exception {
      if (mounted) showEchoToast(context, l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
      if (mounted && identical(_source, source)) source.changed();
    }
  }

  /// 选目录（[expected] 是要重新授权的那个），登记后立即扫描。
  Future<void> _choose([LocalMusicFolder? expected]) => _run((source) async {
    if (expected != null) {
      showEchoToast(context, context.l10n.libraryFolderChooseSame);
    }
    final chosen = await source.chooseFolder(context, expected?.id);
    if (chosen == null || !mounted) return;
    // 新目录按默认规则直接加入，规则之后在目录菜单里改。
    await source.importSettings.confirm(chosen.token, chosen.rules);
    await source.scanFolder(chosen.id);
  });

  Future<void> _open(LocalMusicFolder folder) async {
    final l10n = context.l10n;
    final usable = folder.hasAccess && folder.storageAvailable;
    final restore = folder.storageAvailable && !folder.hasAccess;
    final action = await showActionSheet<String>(
      context,
      title: folder.name,
      note: folder.location,
      rows: [
        restore
            ? ('restore', Icons.lock_open_rounded, l10n.libraryFolderRestore)
            : ('scan', Icons.refresh_rounded, l10n.rescan),
        if (usable) ('reread', Icons.sell_outlined, l10n.scanReread),
        ('rules', Icons.tune_rounded, l10n.scanFolderRules),
        ('remove', Icons.delete_outline_rounded, l10n.remove),
      ],
      destructive: const {'remove'},
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'restore':
        await _choose(folder);
      case 'scan' || 'reread':
        await _run((s) => s.scanFolder(folder.id, reread: action == 'reread'));
      case 'rules':
        await _run((source) async {
          final rules = await editFolderRules(
            context,
            folder.location ?? folder.name,
            folder.rules,
          );
          if (rules == null || !mounted) return;
          await source.importSettings.update(folder.id, rules);
          if (usable) await source.scanFolder(folder.id);
        });
      case 'remove':
        final confirmed = await showActionSheet<bool>(
          context,
          title: folder.name,
          note: l10n.removeFolderKeepsFiles,
          rows: [(true, Icons.delete_outline_rounded, l10n.remove)],
          destructive: const {true},
        );
        if (confirmed == true && mounted) {
          await _run((s) => s.forgetFolder(folder.id));
        }
    }
  }

  bool get _manualScan => _scan?.isScanning == true && _scan?.automatic != true;

  String _status(LocalMusicFolder folder) {
    final l10n = context.l10n;
    final scan = _scan;
    if (scan != null && scan.isScanning && scan.folderId == folder.id) {
      return scanProgressLabel(l10n, scan);
    }
    if (!folder.storageAvailable) return l10n.folderOffline;
    if (!folder.hasAccess) return l10n.libraryFolderNoAccess;
    if (scan?.folderErrors[folder.id] case final code?) {
      return scanFailureLabel(l10n, code);
    }
    if (scan?.folderId == folder.id && scan?.errorCode != null) {
      return scanFailureLabel(l10n, scan!.errorCode);
    }
    if (scan?.folderId == folder.id && scan?.partialPlaylists == true) {
      return l10n.scanDiscoveryPartial;
    }
    if (folder.lastAttemptFailed) return l10n.libraryFolderLastScanFailed;
    return switch (folder.lastScanAt) {
      final at? => l10n.libraryLastScanAt(
        DateFormat.MMMd(l10n.intlLocale).add_Hm().format(at),
      ),
      null => l10n.libraryNeverScanned,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final folders = _folders ?? const <LocalMusicFolder>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 加入或移除目录时，那一行原位展开或收起；首次读到列表时不播。
        AnimatedRows(
          key: ValueKey(_folders != null),
          children: [
            for (final (i, folder) in folders.indexed)
              SettingRowFrame(
                key: ValueKey(folder.id),
                first: i == 0,
                inset: 62,
                child: PressHighlight(
                  onTap: _busy || _manualScan ? null : () => _open(folder),
                  semanticLabel: folder.name,
                  child: SettingRowBody(
                    label: folder.name,
                    sub: [?folder.location, _status(folder)].join('\n'),
                    leading: SettingTile(
                      icon: folder.storageAvailable && folder.hasAccess
                          ? Icons.folder_outlined
                          : Icons.folder_off_outlined,
                    ),
                    trailing: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: c.fg3,
                    ),
                  ),
                ),
              ),
          ],
        ),
        SettingRowFrame(
          first: folders.isEmpty,
          inset: 62,
          child: PressHighlight(
            onTap: _busy || _manualScan ? null : () => _choose(),
            semanticLabel: l10n.libraryAddFolder,
            child: SettingRowBody(
              label: l10n.libraryAddFolder,
              sub: _folders != null && folders.isEmpty
                  ? l10n.libraryFoldersHint
                  : null,
              labelColor: settingsAccent(context),
              leading: const SettingTile(icon: Icons.add_rounded),
            ),
          ),
        ),
      ],
    );
  }
}
