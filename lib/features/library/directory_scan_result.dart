import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../l10n/localization.dart';
import 'scan_status.dart';

class DirectoryScanResult extends StatelessWidget {
  const DirectoryScanResult({
    super.key,
    required this.scan,
    this.folder,
    this.folders = const [],
    this.onFolderAction,
    this.onRetry,
    this.onRestore,
    this.onRules,
  });
  final LocalScanSnapshot scan;
  final LocalMusicFolder? folder;
  final List<LocalMusicFolder> folders;
  final void Function(LocalMusicFolder folder, bool restore)? onFolderAction;
  final VoidCallback? onRetry, onRestore, onRules;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String reason(String value) => switch (value) {
      'Duration' => l.scanDurationReason,
      'Size' => l.scanSizeReason,
      'Format' => l.scanFormatReason,
      'Directory' => l.scanDirectoryReason,
      'Name' => l.scanNameReason,
      'ReadFailure' => l.scanReadReason,
      _ => value,
    };
    final offline =
        scan.folderErrors.isEmpty && scan.errorCode == 'storageOffline';
    final restore =
        scan.folderErrors.isEmpty && scan.errorCode == 'folderPermission';
    final failed = scan.phase == LocalScanPhase.error;
    final noChanges =
        scan.phase == LocalScanPhase.completed &&
        scan.errorCode == null &&
        scan.folderErrors.isEmpty &&
        scan.insertedCount == 0 &&
        scan.updatedCount == 0 &&
        scan.deletedCount == 0 &&
        scan.importedPlaylists == 0 &&
        !scan.partialPlaylists;
    final filtered = scan.skipReasons.entries.any(
      (e) =>
          e.value > 0 &&
          const {
            'Duration',
            'Size',
            'Format',
            'Directory',
            'Name',
          }.contains(e.key),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(
            offline
                ? l.folderOffline
                : switch (scan.phase) {
                    LocalScanPhase.cancelled => l.scanCancelled,
                    _ when scan.folderErrors.isNotEmpty =>
                      l.scanFoldersIncomplete(scan.folderErrors.length),
                    LocalScanPhase.error => scanFailureLabel(l, scan.errorCode),
                    _ when scan.errorCode != null || scan.partialPlaylists =>
                      l.scanPartial,
                    _ => l.scanDone,
                  },
          ),
          subtitle: Text(
            [
              if (folder != null) folder!.location ?? folder!.name,
              if (offline)
                l.folderReconnect
              else if (restore)
                l.folderScanPermission,
              if (scan.scannedFiles case final files?)
                l.scanFilesAndTracks(files, scan.scannedTracks),
              if (noChanges && scan.skippedCount == 0)
                l.folderNoChanges
              else if (!failed || scan.scannedCount > 0)
                l.scanTotals(
                  scan.insertedCount,
                  scan.updatedCount,
                  scan.skippedCount,
                  scan.deletedCount,
                ),
              if (scan.unmatchedCueCount > 0 || scan.importedPlaylists > 0)
                l.scanExtras(scan.unmatchedCueCount, scan.importedPlaylists),
              if (scan.errorCode == 'partialScan') l.someTracksUnreadable,
              if (scan.partialPlaylists) l.scanDiscoveryPartial,
            ].join('\n'),
          ),
        ),
        for (final error in scan.folderErrors.entries)
          _failedFolder(l, error.key, error.value),
        if (folder != null &&
            scan.folderErrors.isEmpty &&
            (failed ||
                offline ||
                scan.errorCode == 'partialScan' ||
                scan.partialPlaylists))
          TextButton(
            onPressed: restore ? onRestore : onRetry,
            child: Text(restore ? l.libraryFolderRestore : l.retry),
          ),
        if (scan.skipReasons.isNotEmpty || scan.skippedSamples.isNotEmpty)
          ExpansionTile(
            title: Text(l.scanWhy),
            children: [
              if (filtered)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: onRules,
                    child: Text(l.folderAdjustRules),
                  ),
                ),
              for (final item in scan.skipReasons.entries)
                ListTile(
                  title: Text(reason(item.key)),
                  trailing: Text('${item.value}'),
                ),
              for (final item in scan.skippedSamples.where(
                (item) => item.name.isNotEmpty,
              ))
                ListTile(
                  title: Text(item.name),
                  subtitle: Text([reason(item.reason), ?item.path].join(' · ')),
                ),
            ],
          ),
      ],
    );
  }

  Widget _failedFolder(AppLocalizations l, String id, String code) {
    final source = folders.where((entry) => entry.id == id).firstOrNull;
    final restore =
        code == 'folderPermission' ||
        (source != null && source.storageAvailable && !source.hasAccess);
    return ListTile(
      key: ValueKey('scan-failure-$id'),
      title: Text(source?.location ?? source?.name ?? id),
      subtitle: Text(
        scanFailureLabel(l, source == null ? 'folderMissing' : code),
      ),
      trailing: source == null
          ? null
          : TextButton(
              onPressed: onFolderAction == null
                  ? null
                  : () => onFolderAction!(source, restore),
              child: Text(restore ? l.libraryFolderRestore : l.retry),
            ),
    );
  }
}
