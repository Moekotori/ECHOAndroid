import 'package:echo_platform/echo_platform.dart';

import '../../l10n/localization.dart';

/// One audio file may yield several CUE movements. Older hosts only provide the track count.
String scanProgressLabel(AppLocalizations l, LocalScanSnapshot scan) {
  final files = scan.scannedFiles;
  final stage = switch (scan.stage) {
    'discovery' => l.scanFindingFiles,
    'playlists' => l.scanImportingPlaylists,
    'finishing' => l.scanFinishing,
    'tracks' when files == 0 => l.scanReadingFiles,
    _ when files != null => l.scanFilesAndTracks(files, scan.scannedTracks),
    _ => l.scanningTrackCount(scan.scannedCount),
  };
  final index = scan.folderIndex;
  if (index == null || scan.folderCount < 2) return stage;
  return l.scanFolderProgress(index, scan.folderCount, stage);
}

String scanFailureLabel(AppLocalizations l, String? error) => switch (error) {
  'storageOffline' => l.folderOffline,
  'folderPermission' => l.libraryFolderNoAccess,
  'folderMissing' => l.scanUnavailableFolder,
  'audioPermission' => l.scanPermissionNeeded,
  'partialScan' => l.someTracksUnreadable,
  'partialPlaylists' => l.scanDiscoveryPartial,
  _ => l.scanFailed,
};
