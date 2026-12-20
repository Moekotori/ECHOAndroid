import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/page_loader.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../connect/pc_catalog_page.dart';
import '../connect/remote_controller.dart';
import '../player/player_controller.dart';

/// Shows the connected computer's registered music folders in the library list.
class PcLibraryFolders extends StatelessWidget {
  const PcLibraryFolders({
    super.key,
    required this.remote,
    required this.query,
    this.library,
  });

  final RemoteController remote;
  final String query;
  final LocalMusicLibrary? library;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: remote,
    builder: (context, _) {
      final session = remote.companion;
      final device = remote.connectedDevice;
      if (session == null || device == null) return const SliverToBoxAdapter();
      return _FolderList(
        key: ObjectKey(session),
        session: session,
        deviceName: device.name,
        query: query,
        onOpen: (folder) {
          final phone = remote.pcOutputOnly ? null : PlayerScope.read(context);
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PcCatalogPage(
                session: session,
                remote: remote,
                phone: phone,
                library: library,
                parent: folder,
                parentKind: LinkCatalogParent.folder,
              ),
            ),
          );
        },
      );
    },
  );
}

class _FolderList extends StatefulWidget {
  const _FolderList({
    super.key,
    required this.session,
    required this.deviceName,
    required this.query,
    required this.onOpen,
  });

  final CompanionSession session;
  final String deviceName, query;
  final ValueChanged<LinkCatalogEntry> onOpen;

  @override
  State<_FolderList> createState() => _FolderListState();
}

class _FolderListState extends State<_FolderList> {
  final _folders = <LinkCatalogEntry>[];
  int? _next = 1;
  Timer? _debounce;
  Completer<void>? _request;
  bool _failed = false;
  final _reveal = AppendReveal();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _FolderList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query == widget.query) return;
    _cancel();
    _folders.clear();
    _next = 1;
    _failed = false;
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _debounce = null;
      unawaited(_load());
    });
  }

  Future<void> _load() async {
    final page = _next;
    if (page == null || _request != null) return;
    final request = Completer<void>();
    setState(() {
      _request = request;
      _failed = false;
    });
    try {
      final result = await widget.session.catalog.browse(
        kind: LinkCatalogKind.folders,
        page: page,
        query: widget.query,
        abort: request.future,
      );
      if (!mounted || !identical(_request, request)) return;
      final folders = result.entries.where((row) => row.kind == 'folder');
      setState(() {
        _reveal.mark(_folders.length);
        _folders.addAll(folders);
        _next = result.hasNext && result.page == page && folders.isNotEmpty
            ? page + 1
            : null;
        _request = null;
      });
    } on Exception {
      if (!mounted || !identical(_request, request)) return;
      setState(() {
        _failed = true;
        _request = null;
      });
    }
  }

  void _cancel() {
    _debounce?.cancel();
    _request?.complete();
    _request = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget heading(String title) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Text(
          title,
          style: TextStyle(color: EchoColors.of(context).fg3, fontSize: 12.5),
        ),
      ),
    );
    final footer = switch ((_failed, _request != null || _debounce != null)) {
      (true, _) => TextButton(
        key: const ValueKey('retry'),
        onPressed: _load,
        child: Text(l10n.retry),
      ),
      (_, true) => Text(l10n.loading, key: const ValueKey('loading')),
      _ when _next != null => const SizedBox.shrink(),
      _ when _folders.isEmpty => Text(
        l10n.libraryNoEntries,
        key: const ValueKey('empty'),
      ),
      _ => const SizedBox.shrink(key: ValueKey('end')),
    };
    return SliverMainAxisGroup(
      slivers: [
        heading(widget.deviceName),
        SliverList.builder(
          itemCount: _folders.length,
          itemBuilder: (context, index) {
            final folder = _folders[index];
            final count = folder.count;
            return _reveal.wrap(
              index,
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(folder.title),
                subtitle: count != null && count > 0
                    ? Text(l10n.trackCount(count))
                    : null,
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => widget.onOpen(folder),
              ),
            );
          },
        ),
        if (!_failed && _request == null && _debounce == null && _next != null)
          SliverPageLoader(key: ValueKey((_next, widget.query)), load: _load)
        else
          SliverToBoxAdapter(
            child: Swap(
              resize: true,
              child: Center(key: footer.key, child: footer),
            ),
          ),
        heading(l10n.local),
      ],
    );
  }
}
