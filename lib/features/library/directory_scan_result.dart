import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../l10n/localization.dart';

class DirectoryScanResult extends StatelessWidget {
  const DirectoryScanResult({
    super.key,
    required this.scan,
    this.folder,
    this.onRetry,
    this.onRestore,
    this.onRules,
  });
  final LocalScanSnapshot scan;
  final LocalMusicFolder? folder;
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
    final offline = scan.errorCode == 'storageOffline';
    final restore = !offline && scan.errorCode == 'folderPermission';
    final failed = scan.phase == LocalScanPhase.error;
    final noChanges =
        scan.phase == LocalScanPhase.completed &&
        scan.errorCode == null &&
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
                    LocalScanPhase.error =>
                      scan.errorCode == 'folderPermission'
                          ? l.libraryFolderNoAccess
                          : l.scanFailed,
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
        if (folder != null &&
            (failed || offline || scan.errorCode == 'partialScan'))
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
              for (final item in scan.skippedSamples)
                ListTile(
                  title: Text(item.name),
                  subtitle: Text([reason(item.reason), ?item.path].join(' · ')),
                ),
            ],
          ),
      ],
    );
  }
}
