import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../design/toast.dart';
import '../../design/motion.dart';
import '../../design/swap.dart';
import 'device_playlist_actions.dart'
    show localCollectionChanges, importM3uPlaylist;
import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';

class DirectoryPlaylistsPage extends StatefulWidget {
  const DirectoryPlaylistsPage({super.key, required this.settings});
  final LocalImportSettings settings;
  @override
  State<DirectoryPlaylistsPage> createState() => _DirectoryPlaylistsPageState();
}

class _DirectoryPlaylistsPageState extends State<DirectoryPlaylistsPage> {
  PlaylistDiscovery? result;
  final imported = <String>{};
  bool busy = false, failed = false, customFolder = false;
  @override
  void initState() {
    super.initState();
    _discover(false);
  }

  Future<void> _discover(bool choose) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final found = await widget.settings.discover(choose: choose);
      if (found != null && mounted) {
        setState(() {
          result = found;
          customFolder = choose;
          imported.clear();
        });
      }
    } on Exception {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _import(DiscoveredPlaylist item) async {
    final l = context.l10n;
    if (item.imported) {
      final accepted = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(item.name),
          content: Text(l.scanUpdateConfirm),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.scanUpdateList),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    setState(() => busy = true);
    try {
      await widget.settings.importPlaylist(item.id);
      localCollectionChanges.value++;
      if (mounted) setState(() => imported.add(item.id));
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.scanDiscover)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: busy ? null : () => _discover(false),
                child: Text(l.scanSavedFolders),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => _discover(true),
                child: Text(l.chooseFolder),
              ),
              TextButton(
                onPressed: busy ? null : () => importM3uPlaylist(context),
                child: Text(l.playlistM3uImport),
              ),
            ],
          ),
          BusyBar(busy: busy),
          ExpandReveal(
            open: failed,
            child: ListTile(title: Text(l.libraryActionFailed)),
          ),
          // 每次扫描的结果整块淡入，高度一并过渡。
          Swap(
            resize: true,
            alignment: Alignment.topCenter,
            child: Column(
              key: ValueKey(result),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result?.hasMore == true)
                  ListTile(
                    title: Text(l.scanMorePlaylists),
                    trailing: TextButton(
                      onPressed: busy ? null : () => _discover(customFolder),
                      child: Text(customFolder ? l.chooseFolder : l.loadMore),
                    ),
                  )
                else if (result?.partial == true)
                  ListTile(title: Text(l.scanDiscoveryPartial)),
                if (result?.items.isEmpty == true && result?.partial != true)
                  ListTile(title: Text(l.scanListEmpty)),
                for (final item
                    in result?.items ?? const <DiscoveredPlaylist>[])
                  ListTile(
                    title: Text(item.name),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.error
                              ? l.libraryActionFailed
                              : l.scanMatched(item.matched, item.total),
                        ),
                        // 导入后按钮文字淡入切换。
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed:
                                busy ||
                                    item.matched == 0 ||
                                    imported.contains(item.id)
                                ? null
                                : () => _import(item),
                            child: Swap(
                              duration: Motion.fast,
                              child: Text(
                                key: ValueKey((
                                  imported.contains(item.id),
                                  item.imported,
                                )),
                                imported.contains(item.id)
                                    ? l.scanImported
                                    : item.imported
                                    ? l.scanUpdateList
                                    : l.scanImportOne,
                              ),
                            ),
                          ),
                        ),
                      ],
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
