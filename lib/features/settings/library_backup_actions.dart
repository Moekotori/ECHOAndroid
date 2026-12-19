import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import 'settings_controller.dart';
import '../../design/echo_dialog.dart';

const _files = LocalLibraryFiles();

Future<void> exportLibraryBackup(BuildContext context) async {
  final preferences = SettingsScope.read(context).backupPreferences();
  if (await _files.exportBackup(preferences) && context.mounted) {
    showEchoToast(context, context.l10n.libraryDocumentSaved);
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
  if (!context.mounted) {
    await _files.discardBackup();
    return;
  }
  final l10n = context.l10n;
  final counts = preview;
  int count(String key) => counts[key] as int? ?? 0;
  final restore = await showEchoDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.restoreBackup),
      content: Text(
        [
          l10n.libraryBackupPreview(
            count('playlists'),
            count('favorites'),
            count('history'),
            count('missing'),
          ),
          if (count('settings') > 0) l10n.libraryBackupPreferences,
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l10n.restoreBackup),
        ),
      ],
    ),
  );
  if (restore != true || !context.mounted) {
    await _files.discardBackup();
    return;
  }
  final result = await _files.restoreBackup();
  final preferences = result['settings'];
  if (preferences is Map) {
    settings.restorePreferences(preferences.cast<String, Object?>());
    await settings.flush();
  }
  localCollectionChanges.value++;
  if (context.mounted) {
    showEchoToast(
      context,
      l10n.libraryBackupRestored(result['missing'] as int? ?? 0),
    );
  }
}
