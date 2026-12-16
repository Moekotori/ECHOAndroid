import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/swap.dart';
import '../../design/choice_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'library_organize_actions.dart';
import 'device_playlist_actions.dart';
import '../../design/echo_dialog.dart';

class LibraryRepairPage extends StatefulWidget {
  const LibraryRepairPage({
    super.key,
    required this.library,
    this.playlistId,
    this.playlistTitle,
  });
  final LocalMusicLibrary library;
  final String? playlistId, playlistTitle;
  @override
  State<LibraryRepairPage> createState() => _RepairState();
}

class _RepairState extends State<LibraryRepairPage> {
  final tools = const LocalLibraryTools();
  late Future<List<LibraryToolRow>> scan = tools.inspect(
    playlistId: widget.playlistId,
  );
  bool busy = false;

  void refresh() {
    final next = tools.inspect(playlistId: widget.playlistId);
    setState(() {
      scan = next;
    });
  }

  Future<void> removeFromPlaylist(LibraryToolRow row) async {
    final playlist = widget.playlistId;
    if (busy || playlist == null) return;
    setState(() => busy = true);
    final l = context.l10n;
    try {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.libraryRemoveFromPlaylist),
          content: Text(
            '${row['title']} · ${widget.playlistTitle ?? l.playlists}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.remove),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      if (await tools.removeMissingPlaylistTrack(
        playlist,
        row['id'] as String,
      )) {
        localCollectionChanges.value++;
      }
      if (mounted) refresh();
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> relink(LibraryToolRow row) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final l = context.l10n;
      final path = row['path'] as String;
      final parts = path.split('/').where((part) => part.isNotEmpty).toList();
      final folders =
          path.contains('://') ||
              parts.any((part) => part == '..' || part == '.')
          ? const <String>[]
          : [
              for (var end = parts.length; end > 0; end--)
                parts.take(end).join('/'),
            ];
      final source = await showChoiceSheet(
        context,
        title: row['title'] as String,
        note: path,
        options: [
          ('library', null),
          ('document', null),
          if (folders.isNotEmpty) ('folder', null),
        ],
        selected: '',
        optionLabel: (v) => switch (v) {
          'document' => l.libraryChooseFiles,
          'folder' => l.libraryRepairFolder,
          _ => l.searchLibrary,
        },
      );
      if (!mounted || source == null) return;
      if (source == 'folder') {
        await relinkFolder(folders);
        return;
      }
      if (source == 'document') {
        if (await tools.repairDocument(row['id'] as String)) {
          localCollectionChanges.value++;
          if (mounted) refresh();
        }
        return;
      }
      final track = await pickLibraryTrack(context, widget.library);
      if (!mounted || track == null) return;
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.libraryRepair),
          content: Text('${row['title']} → ${track.title}\n${track.artist}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l.save),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await tools.repair(row['id'] as String, track.id);
      localCollectionChanges.value++;
      if (mounted) refresh();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> relinkFolder(List<String> folders) async {
    final l = context.l10n;
    final oldFolder = folders.length == 1
        ? folders.single
        : await showChoiceSheet(
            context,
            title: l.libraryRepairOldFolder,
            options: [for (final folder in folders) (folder, null)],
            selected: '',
            optionLabel: (folder) => folder,
          );
    if (!mounted || oldFolder == null) return;
    final preview = await tools.previewFolderRepair(oldFolder);
    if (!mounted || preview == null) return;
    final matched = preview['matched'] as int;
    final samples = (preview['samples'] as List).cast<String>();
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.libraryRepairFolder),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$oldFolder → ${preview['newFolder']}'),
              Text(
                l.libraryRepairFolderPreview(
                  matched,
                  preview['missing'] as int,
                ),
              ),
              for (final sample in samples)
                Text(sample, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: matched == 0 ? null : () => Navigator.pop(dialog, true),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final count = await tools.applyFolderRepair(preview['token'] as String);
    localCollectionChanges.value++;
    if (!mounted) return;
    refresh();
    showEchoToast(context, l.libraryRepairFolderDone(count));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.playlistId == null
            ? context.l10n.libraryRepair
            : context.l10n.playlistMissingTracks,
      ),
    ),
    body: FutureBuilder<List<LibraryToolRow>>(
      future: scan,
      builder: (context, snapshot) => Swap(child: _body(context, snapshot)),
    ),
  );

  Widget _body(
    BuildContext context,
    AsyncSnapshot<List<LibraryToolRow>> snapshot,
  ) {
    if (snapshot.hasError) {
      return Center(
        key: const ValueKey('error'),
        child: TextButton(onPressed: refresh, child: Text(context.l10n.retry)),
      );
    }
    if (snapshot.connectionState != ConnectionState.done) {
      return const Center(
        key: ValueKey('loading'),
        child: CircularProgressIndicator(),
      );
    }
    final rows = snapshot.requireData;
    if (rows.isEmpty) {
      return Center(
        key: const ValueKey('empty'),
        child: Text(context.l10n.libraryNoMissing),
      );
    }
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, i) => ListTile(
        title: Text(rows[i]['title'] as String),
        subtitle: Text('${rows[i]['artist']} · ${rows[i]['path']}'),
        trailing: widget.playlistId == null
            ? const Icon(Icons.link)
            : IconButton(
                tooltip: context.l10n.libraryRemoveFromPlaylist,
                icon: const Icon(Icons.playlist_remove_rounded),
                onPressed: busy ? null : () => removeFromPlaylist(rows[i]),
              ),
        onTap: busy ? null : () => relink(rows[i]),
      ),
    );
  }
}
