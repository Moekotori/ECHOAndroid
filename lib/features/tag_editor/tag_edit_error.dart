import 'package:flutter/services.dart';

import '../../l10n/localization.dart';

String tagEditError(AppLocalizations l, Exception error) {
  if (error is! PlatformException) return l.libraryActionFailed;
  return switch (error.code) {
    'unsupportedFormat' => l.tagUnsupportedFormat,
    'notEditable' => l.tagFileReadOnly,
    'trackMissing' => l.localTrackRemoved,
    'folderWritePermission' || 'folderPermission' => l.tagFolderWritePermission,
    'permissionDenied' || 'permissionUnavailable' => l.tagWritePermission,
    'scanBusy' || 'tagWriteBusy' => l.tagScanBusy,
    'invalidArtwork' || 'unsupportedImage' => l.tagInvalidCover,
    'tagReadFailed' => l.tagReadFailed,
    'indexUpdateFailed' => l.tagIndexUpdateFailed,
    'tagSourceChanged' => l.tagSourceChanged,
    'tagRecoveryRequired' => l.tagRecoveryRequired,
    'writeFailed' => l.tagWriteFailed,
    _ => l.libraryActionFailed,
  };
}

bool canRetryTagEdit(Exception error) =>
    error is! PlatformException ||
    !const {
      'unsupportedFormat',
      'notEditable',
      'trackMissing',
      'indexUpdateFailed',
    }.contains(error.code);
