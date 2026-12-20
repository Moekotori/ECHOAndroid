import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import '../lyrics/lyrics_font.dart';
import '../player/player_controller.dart';
import 'settings_controller.dart';
import '../../design/echo_dialog.dart';

const _files = LocalLibraryFiles();

Future<void> exportLibraryBackup(BuildContext context) async {
  final preferences = SettingsScope.read(context).backupPreferences();
  try {
    if (await _files.exportBackup(preferences) && context.mounted) {
      showEchoToast(context, context.l10n.libraryDocumentSaved);
    }
  } on Exception {
    if (context.mounted)
      showEchoToast(context, context.l10n.libraryActionFailed);
  }
}

Future<void> restoreLibraryBackup(BuildContext context) async {
  final settings = SettingsScope.read(context);
  final Map<String, Object?>? preview;
  try {
    preview = await _files.pickBackup();
  } on PlatformException catch (failure) {
    if (!context.mounted) return;
    final l = context.l10n;
    showEchoToast(context, switch (failure.code) {
      'documentUnavailable' || 'permissionDenied' => l.backupUnreadable,
      'backupInvalid' => l.backupInvalid,
      _ => l.backupPreviewFailed,
    });
    return;
  }
  if (preview == null) return;
  final session = preview['session'] as String?;
  var counts = preview;
  var consumed = false;
  try {
    if (!context.mounted) return;
    final l = context.l10n;
    int count(String key) => counts[key] as int? ?? 0;
    while (context.mounted) {
      final action = await showEchoDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.restoreBackup),
          scrollable: true,
          content: Text(
            [
              l.libraryBackupPreview(
                count('playlists'),
                count('favorites'),
                count('history'),
                count('missing'),
              ),
              if (count('albums') > 0) l.backupAlbumCount(count('albums')),
              if (count('clips') > 0) l.backupRanges(count('clips')),
              if (count('lyrics') > 0) l.backupLyricsCount(count('lyrics')),
              if (count('settings') > 0) l.libraryBackupPreferences,
              if (count('appearance') > 0) l.backupAppearance,
              if (count('unavailableFiles') > 0)
                l.backupFileAccess(count('unavailableFiles')),
              if (count('skipped') > 0) l.backupOtherSkipped(count('skipped')),
              if (count('skippedAssets') > 0)
                l.backupSkippedAssets(count('skippedAssets')),
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            if (session != null && count('unavailableFiles') > 0)
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'folder'),
                child: Text(l.backupRelink),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, 'restore'),
              child: Text(l.restoreBackup),
            ),
          ],
        ),
      );
      if (action == null || !context.mounted) return;
      if (action == 'folder' && session != null) {
        try {
          counts = await _files.relinkBackupFolder(session) ?? counts;
        } on Exception {
          if (context.mounted) showEchoToast(context, l.backupUnreadable);
        }
        continue;
      }
      if (action != 'restore') return;
      final result = await _files.restoreBackup(session);
      consumed = true;
      final preferences = result['settings'];
      if (preferences is Map) {
        settings.restorePreferences(preferences.cast<String, Object?>());
        await settings.flush();
      }
      if (result['font'] == true) {
        final font = await loadLyricsFont();
        if (font != null) settings.setImportedLyricsFont(font);
      }
      localCollectionChanges.value++;
      if (context.mounted) {
        final player = context
            .getInheritedWidgetOfExactType<PlayerScope>()
            ?.notifier;
        if (count('lyrics') > 0 && player?.track != null)
          player!.refreshLyrics(player.track!.id);
        final missing = result['missing'] as int? ?? 0;
        final skipped = result['skipped'] as int? ?? 0;
        showEchoToast(
          context,
          skipped == 0
              ? l.libraryBackupRestored(missing)
              : l.backupPartial(skipped + missing),
        );
      }
      return;
    }
  } on Exception {
    if (context.mounted)
      showEchoToast(context, context.l10n.backupRestoreFailed);
  } finally {
    if (!consumed) await _files.discardBackup(session);
  }
}
