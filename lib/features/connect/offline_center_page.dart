import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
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
  late var _rows = _read();

  /// 每次读到列表时错开淡入，往回滚动时旧行不重播。
  final _reveal = AppendReveal();

  Future<List<Map<Object?, Object?>>> _read() => _offline.saved().then((rows) {
    _reveal.mark(0);
    return rows;
  });
  late final _navidrome = _loadServers();

  Future<List<CloudSource>> _loadServers() async {
    try {
      final data = await CloudLibrary.device?.sources();
      return data?.entries
              .where((source) => source.provider == CloudProvider.navidrome)
              .toList() ??
          [];
    } on Exception {
      return [];
    }
  }

  Future<void> _play(String id) async {
    try {
      await _offline.play(id);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.offlineFileError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return LargeTitleScaffold(
      title: l.offlineCenterTitle,
      onBack: () => Navigator.maybePop(context),
      slivers: [
        SliverToBoxAdapter(
          child: FutureBuilder(
            future: _navidrome,
            builder: (context, snapshot) => Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final server in snapshot.data ?? const <CloudSource>[])
                    ListTile(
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
                ],
              ),
            ),
          ),
        ),
        FutureBuilder(
          future: _rows,
          builder: (context, snapshot) {
            final rows = snapshot.data;
            if (rows != null && rows.isEmpty && !snapshot.hasError) {
              return EchoEmptyState(
                icon: Icons.download_done_rounded,
                title: l.offlineCenterEmptyTitle,
                detail: l.offlineCenterEmpty,
              ).sliver();
            }
            if (rows == null || rows.isEmpty) {
              return SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: rows == null && !snapshot.hasError
                      ? const LinearProgressIndicator()
                      : Text(
                          snapshot.hasError
                              ? l.offlineFileError
                              : l.offlineCenterEmpty,
                        ),
                ),
              );
            }
            return SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final row = rows[i];
                return _reveal.wrap(
                  i,
                  Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      title: Text(row['name'] as String),
                      subtitle: Text(
                        row['source'] == 'pc'
                            ? l.offlineFromComputer
                            : l.offlineFromNetwork,
                      ),
                      leading: const Icon(Icons.offline_pin_outlined),
                      onTap: () => _play(row['id'] as String),
                    ),
                  ),
                );
              },
            );
          },
        ),
        SliverToBoxAdapter(
          child: TextButton(
            onPressed: () => setState(() => _rows = _read()),
            child: Text(l.lastFmRefresh),
          ),
        ),
      ],
    );
  }
}
