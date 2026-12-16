import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/choice_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_library_page.dart';
import 'device_playlist_actions.dart';
import 'track.dart';
import '../../design/echo_dialog.dart';

Future<Track?> pickLibraryTrack(
  BuildContext context,
  LocalMusicLibrary library,
) async {
  Track? picked;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: DeviceLibraryPage(
          library: library,
          focusSearch: true,
          onSelectTrack: (track) async {
            picked = track;
            return true;
          },
        ),
      ),
    ),
  );
  return picked;
}

Future<void> selectVersion(BuildContext context, Track track) async {
  const tools = LocalLibraryTools();
  final l = context.l10n;
  try {
    final rows = await tools.versions(track.id);
    if (!context.mounted) return;
    final titles = {
      '': l.libraryAutomaticVersion,
      for (final row in rows) row['id'] as String: row['title'] as String,
    };
    final chosen = await showChoiceSheet(
      context,
      title: l.libraryVersions,
      note: track.title,
      options: [
        ('', null),
        for (final row in rows)
          (
            row['id'] as String,
            [
              row['path'],
              if (row['rate'] != null) '${row['rate']} Hz',
            ].nonNulls.join(' · '),
          ),
      ],
      selected:
          rows.where((r) => r['preferred'] == true).firstOrNull?['id']
              as String? ??
          '',
      optionLabel: (id) => titles[id] ?? id,
    );
    if (chosen != null) {
      await tools.prefer(track.id, chosen.isEmpty ? null : chosen);
    }
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}

Future<void> createFileList(
  BuildContext context, {
  String? id,
  String? currentName,
}) async {
  final l = context.l10n;
  var name = currentName ?? '';
  final folder = await showEchoDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(l.libraryFileList),
        content: id == null
            ? TextField(
                maxLength: 100,
                autofocus: true,
                decoration: InputDecoration(labelText: l.libraryPlaylistName),
                onChanged: (v) => update(() => name = v.trim()),
              )
            : null,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: name.isEmpty ? null : () => Navigator.pop(dialog, true),
            child: Text(l.folders),
          ),
          FilledButton(
            onPressed: name.isEmpty ? null : () => Navigator.pop(dialog, false),
            child: Text(l.libraryChooseFiles),
          ),
        ],
      ),
    ),
  );
  if (folder == null) return;
  try {
    if (await const LocalLibraryTools().createFiles(name, folder, id: id) !=
        null) {
      localCollectionChanges.value++;
    }
  } on PlatformException catch (e) {
    if (context.mounted) {
      showEchoToast(
        context,
        e.code == 'fileGrantLimit'
            ? l.libraryFileGrantLimit
            : l.libraryActionFailed,
      );
    }
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}
