import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/search_field.dart';
import '../../design/stagger.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../navidrome/navidrome_page.dart';
import '../settings/settings_scaffold.dart';

class OfflineCenterPage extends StatefulWidget {
  const OfflineCenterPage({super.key});

  @override
  State<OfflineCenterPage> createState() => _OfflineCenterPageState();
}

class _OfflineCenterPageState extends State<OfflineCenterPage> {
  static const _offline = OfflineAudio();
  final _search = TextEditingController();
  final _reveal = AppendReveal();
  List<Map<Object?, Object?>> _files = const [];
  List<CloudSource> _servers = const [];
  bool _readingFiles = false, _readingServers = false;
  bool _fileError = false, _serverError = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _refresh() {
    unawaited(_loadFiles());
    unawaited(_loadServers());
  }

  // These sources are independent. A failed refresh must not hide usable rows.
  Future<void> _loadFiles() async {
    if (_readingFiles) return;
    setState(() {
      _readingFiles = true;
      _fileError = false;
    });
    try {
      final files = await _offline.saved();
      if (!mounted) return;
      _files = files;
      _reveal.mark(0);
    } on Exception {
      _fileError = true;
    } finally {
      if (mounted) setState(() => _readingFiles = false);
    }
  }

  Future<void> _loadServers() async {
    if (_readingServers) return;
    setState(() {
      _readingServers = true;
      _serverError = false;
    });
    try {
      final data = await CloudLibrary.device?.sources();
      if (!mounted) return;
      _servers = [
        for (final server in data?.entries ?? const <CloudSource>[])
          if (server.provider == CloudProvider.navidrome) server,
      ];
    } on Exception {
      _serverError = true;
    } finally {
      if (mounted) setState(() => _readingServers = false);
    }
  }

  Future<void> _play(String id) async {
    try {
      await _offline.play(id);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.offlineFileError);
    }
  }

  Widget _retry(String message, VoidCallback retry) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: 20, end: 8),
      child: Row(
        children: [
          Expanded(child: Semantics(liveRegion: true, child: Text(message))),
          TextButton(onPressed: retry, child: Text(context.l10n.retry)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final loading = _readingServers || _readingFiles;
    final term = _query.toLowerCase();
    bool matches(String text) => text.toLowerCase().contains(term);
    String source(Map<Object?, Object?> row) =>
        row['source'] == 'pc' ? l.offlineFromComputer : l.offlineFromNetwork;
    final files = term.isEmpty
        ? _files
        : [
            for (final file in _files)
              if (matches(file['name'] as String) || matches(source(file)))
                file,
          ];
    final servers = [
      for (final server in _servers)
        if (matches(server.name) || matches(l.offlineFromNavidrome)) server,
    ];
    final empty = files.isEmpty && servers.isEmpty;
    final partial = _fileError || _serverError;
    final hasRows = _files.isNotEmpty || _servers.isNotEmpty;
    return LargeTitleScaffold(
      title: l.offlineCenterTitle,
      onBack: () => Navigator.maybePop(context),
      trailing: loading
          ? Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: l.loading,
                ),
              ),
            )
          : EchoIconButton(
              label: l.offlineRefresh,
              icon: Icons.refresh_rounded,
              size: 48,
              onTap: _refresh,
            ),
      slivers: [
        if (_files.length + _servers.length >= 8 || _search.text.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: EchoSearchField(
                controller: _search,
                hint: l.offlineFind,
                onChanged: (value) => setState(() => _query = value.trim()),
              ),
            ),
          ),
        if (_serverError) _retry(l.offlineServersFailed, _loadServers),
        if (_fileError) _retry(l.offlineListFailed, _loadFiles),
        for (final server in servers)
          SliverToBoxAdapter(
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                title: Text(server.name),
                subtitle: Text(l.offlineFromNavidrome),
                leading: const Icon(Icons.storage_outlined),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => NavidromePage(
                      library: const NavidromeLibrary(),
                      source: server,
                      detail: NavidromeView.offline,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (empty && !loading && (!partial || (term.isNotEmpty && hasRows)))
          EchoEmptyState(
            icon: term.isEmpty
                ? Icons.download_done_rounded
                : Icons.search_rounded,
            title: partial
                ? l.offlineNoLocalMatch
                : term.isEmpty
                ? l.offlineCenterEmptyTitle
                : l.searchNoResultsTitle(_query),
            detail: term.isEmpty ? l.offlineCenterEmpty : null,
            action: term.isEmpty ? null : l.clearSearch,
            onAction: term.isEmpty
                ? null
                : () {
                    _search.clear();
                    setState(() => _query = '');
                  },
          ).sliver(),
        SliverList.builder(
          itemCount: files.length,
          itemBuilder: (context, i) {
            final row = files[i];
            return _reveal.wrap(
              i,
              Material(
                key: ValueKey(row['id']),
                type: MaterialType.transparency,
                child: ListTile(
                  title: Text(row['name'] as String),
                  subtitle: Text(source(row)),
                  leading: const Icon(Icons.offline_pin_outlined),
                  onTap: () => _play(row['id'] as String),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
