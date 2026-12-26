import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'playlist_action_sheet.dart';
import 'playlist_history.dart';

/// Folder names belong to the library. No filesystem paths are created.
Future<String?> choosePlaylistFolder(
  BuildContext context, {
  required bool editing,
}) async {
  final l = context.l10n;
  try {
    final folders = await const LocalCollections().folders();
    if (!context.mounted) return null;
    final result = await showActionSheet<String>(
      context,
      title: l.playlistFolders,
      rows: [
        if (!editing) ('/', Icons.folder_copy_outlined, l.playlistAllFolders),
        if (editing)
          ('//', Icons.create_new_folder_outlined, l.playlistNewFolder),
        ('', Icons.folder_off_outlined, l.playlistUngrouped),
        for (final path in folders) (path, Icons.folder_outlined, path),
      ],
    );
    if (!context.mounted || result != '//') return result;
    String? path;
    return await showEchoDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(l.playlistNewFolder),
          content: TextField(
            autofocus: true,
            maxLength: 365,
            decoration: InputDecoration(
              helperText: l.playlistFolderPath,
              helperMaxLines: 4,
            ),
            onChanged: (value) => update(() {
              final parts = value.split('/').map((s) => s.trim()).toList();
              path =
                  parts.length <= 6 &&
                      parts.every(
                        (s) =>
                            s.isNotEmpty &&
                            s.length <= 60 &&
                            s != '.' &&
                            s != '..' &&
                            !RegExp(r'[\x00-\x1F\x7F]').hasMatch(s),
                      )
                  ? parts.join('/')
                  : null;
            }),
            onSubmitted: (_) {
              if (path != null) Navigator.pop(dialog, path);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: path == null
                  ? null
                  : () => Navigator.pop(dialog, path),
              child: Text(l.save),
            ),
          ],
        ),
      ),
    );
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
    return null;
  }
}

class PlaylistSections extends StatelessWidget {
  const PlaylistSections({
    super.key,
    required this.scope,
    required this.folder,
    required this.onScope,
    required this.onFolder,
  });
  final String scope;
  final String? folder;
  final ValueChanged<String> onScope;
  final VoidCallback onFolder;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: onFolder,
                    icon: Icon(
                      folder == null
                          ? Icons.folder_outlined
                          : Icons.folder_open_rounded,
                      size: 20,
                    ),
                    label: Text(
                      folder == null
                          ? l.playlistAllFolders
                          : folder!.isEmpty
                          ? l.playlistUngrouped
                          : folder!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: l.playlistHistory,
                icon: const Icon(Icons.history_rounded),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const PlaylistHistoryPage(),
                  ),
                ),
              ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (value, label) in [
                  ('', l.all),
                  ('regular', l.playlistRegular),
                  ('smart', l.playlistSmart),
                  ('files', l.playlistFileLists),
                  ('pinned', l.playlistHomePinned),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: value == scope,
                      showCheckmark: false,
                      selectedColor: c.fg,
                      backgroundColor: c.surface,
                      labelStyle: TextStyle(
                        color: value == scope ? c.bg : c.fg,
                        fontWeight: FontWeight.w600,
                      ),
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      onSelected: (_) => onScope(value),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlaylistPlaybackBar extends StatelessWidget {
  const PlaylistPlaybackBar({super.key, required this.onAction});
  final ValueChanged<PlaylistAction>? onAction;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: onAction == null
                  ? null
                  : () => onAction!(PlaylistAction.play),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(l.playlistPlayAll),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: l.shuffle,
            onPressed: onAction == null
                ? null
                : () => onAction!(PlaylistAction.shuffle),
            icon: const Icon(Icons.shuffle_rounded),
          ),
          IconButton(
            tooltip: l.addToQueue,
            onPressed: onAction == null
                ? null
                : () => onAction!(PlaylistAction.enqueue),
            icon: const Icon(Icons.playlist_add_rounded),
          ),
        ],
      ),
    );
  }
}
