import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../l10n/localization.dart';
import '../../design/choice_sheet.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import 'library_organize_actions.dart';
import 'device_playlist_picker.dart';
import '../../design/echo_dialog.dart';

class PlaylistImportReview extends StatefulWidget {
  const PlaylistImportReview({
    super.key,
    required this.preview,
    required this.library,
  });
  final Map<String, Object?> preview;
  final LocalMusicLibrary library;
  @override
  State<PlaylistImportReview> createState() => _ReviewState();
}

class _ReviewState extends State<PlaylistImportReview> {
  static const tools = LocalLibraryTools();
  late int matched = widget.preview['matched'] as int;
  late int duplicates = widget.preview['duplicates'] as int? ?? 0;
  int offset = 0;
  int get session => widget.preview['session'] as int;
  late Future<List<LibraryToolRow>> rows = tools.review(session, 0);
  bool busy = false;
  void load(int start) => setState(() {
    offset = start;
    rows = tools.review(session, start);
  });
  Future<void> correct(LibraryToolRow row) async {
    if (busy) return;
    setState(() => busy = true);
    final l = context.l10n;
    try {
      final candidates = (row['choices'] as List).cast<LibraryToolRow>();
      // 候选用曲目 ID 作值；搜索和跳过用不会与 ID 相撞的保留值。
      const search = '\u0000search', skip = '\u0000skip';
      final labels = {
        for (final c in candidates) c['id'] as String: c['title'] as String,
        search: l.searchLibrary,
        skip: l.librarySkipEntry,
      };
      final picked = await showChoiceSheet(
        context,
        title: row['name'] as String,
        options: [
          for (final c in candidates)
            (c['id'] as String, '${c['artist']} · ${c['path']}'),
          (search, null),
          (skip, null),
        ],
        selected: '',
        optionLabel: (v) => labels[v] ?? v,
      );
      if (!mounted || picked == null) return;
      String? id = picked == search || picked == skip ? null : picked;
      if (picked == search) {
        id = (await pickLibraryTrack(context, widget.library))?.id;
        if (id == null) return;
      }
      final count = await tools.correct(session, row['index'] as int, id);
      if (mounted) {
        matched = count.matched;
        duplicates = count.duplicates;
        load(offset);
      }
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> accept() async {
    final targets = (widget.preview['targets'] as List? ?? const [])
        .cast<LibraryToolRow>();
    final paged = widget.preview['pagedTargets'] == true;
    if (targets.isEmpty && !paged) {
      Navigator.pop(context, true);
      return;
    }
    setState(() => busy = true);
    final l = context.l10n;
    try {
      final mode = await showChoiceSheet(
        context,
        title: l.playlistM3uImport,
        options: const [('new', null), ('append', null), ('replace', null)],
        selected: 'new',
        optionLabel: (option) => switch (option) {
          'append' => l.playlistM3uAppend,
          'replace' => l.playlistM3uReplace,
          _ => l.newPlaylist,
        },
      );
      if (!mounted || mode == null) return;
      if (mode == 'new') {
        Navigator.pop(context, true);
        return;
      }
      final title = mode == 'append'
          ? l.playlistM3uAppend
          : l.playlistM3uReplace;
      final Map row;
      final String target;
      if (paged) {
        final picked = (await pickLocalPlaylist(
          context,
          trackIds: const [],
          header: title,
          allowCreate: false,
        ))?.row;
        if (!mounted || picked == null || picked.revision == null) return;
        target = picked.id;
        row = {
          'name': picked.title,
          'count': picked.count,
          'revision': picked.revision,
        };
      } else {
        final byId = {for (final row in targets) row['id'] as String: row};
        final picked = await showChoiceSheet(
          context,
          title: title,
          options: [
            for (final item in targets)
              (item['id'] as String, l.trackCount(item['count'] as int)),
          ],
          selected: '',
          optionLabel: (id) => byId[id]!['name'] as String,
        );
        if (!mounted || picked == null) return;
        target = picked;
        row = byId[target]!;
      }
      final before = row['count'] as int;
      final after = matched + (mode == 'append' ? before : 0);
      if (after > 10000) {
        showEchoToast(context, l.playlistTooLarge);
        return;
      }
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(row['name'] as String),
          content: Text(l.playlistM3uTargetPreview(before, after)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                mode == 'append' ? l.playlistM3uAppend : l.playlistM3uReplace,
              ),
            ),
          ],
        ),
      );
      if (mounted && confirmed == true) {
        Navigator.pop(context, <String, Object?>{
          'target': target,
          'mode': mode,
          'revision': row['revision'],
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final total = widget.preview['total'] as int;
    final states = {
      'Skipped': l.librarySkipEntry,
      'Missing': l.libraryUnmatched,
      'Ambiguous': l.libraryAmbiguous,
    };
    return Scaffold(
      appBar: AppBar(title: Text(widget.preview['name'] as String)),
      body: Column(
        children: [
          ListTile(
            title: Text(l.playlistM3uPreview(matched, total)),
            subtitle: Text(
              l.playlistM3uImportCounts(total - matched, duplicates),
            ),
            trailing: FilledButton(
              onPressed: busy || matched == 0 ? null : accept,
              child: Text(l.playlistM3uImport),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<LibraryToolRow>>(
              future: rows,
              builder: (context, snapshot) {
                // 每个分支都包同一个 Swap：读取中、失败与这一页之间淡入淡出，
                // 翻页时新页淡入。
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Swap(
                    child: Center(
                      key: ValueKey('loading'),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                if (snapshot.hasError) {
                  return Swap(
                    child: Center(
                      key: const ValueKey('error'),
                      child: TextButton(
                        onPressed: () => load(offset),
                        child: Text(l.retry),
                      ),
                    ),
                  );
                }
                final entries = snapshot.requireData;
                return Swap(
                  child: ListView.builder(
                    key: ValueKey(('page', offset, snapshot.data)),
                    itemCount: entries.length,
                    itemBuilder: (context, i) {
                      final row = entries[i];
                      final selected = row['selected'] as LibraryToolRow?;
                      return ListTile(
                        title: Text(
                          '${(row['index'] as int) + 1}. ${row['name']}',
                        ),
                        subtitle: Text(
                          selected == null
                              ? states[row['state']] ?? l.libraryUnmatched
                              : '${selected['title']} · ${selected['artist']}\n${selected['path']}',
                        ),
                        trailing: const Icon(Icons.edit_outlined),
                        onTap: busy ? null : () => correct(row),
                      );
                    },
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  tooltip: l.previousPage,
                  onPressed: busy || offset == 0
                      ? null
                      : () => load(offset - 40),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${offset ~/ 40 + 1} / ${(total + 39) ~/ 40}'),
                IconButton(
                  tooltip: l.nextPage,
                  onPressed: busy || offset + 40 >= total
                      ? null
                      : () => load(offset + 40),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
