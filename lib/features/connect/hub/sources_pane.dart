import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../design/stagger.dart';
import '../../../design/toast.dart';
import 'hub_models.dart';
import 'hub_sheets.dart';
import 'hub_widgets.dart';
import '../../../l10n/localization.dart';
import '../../../design/glass.dart';

/// 「来源」分页：已接入的媒体服务器与网盘、局域网里发现的服务器、可添加的类型。
class SourcesPane extends StatefulWidget {
  const SourcesPane({super.key, required this.data});
  final HubSnapshot data;

  @override
  State<SourcesPane> createState() => _SourcesPaneState();
}

class _SourcesPaneState extends State<SourcesPane> {
  late final _sources = [...widget.data.sources];
  late final _lan = [...widget.data.lanServers];

  /// 局域网服务器：DLNA 直接加入，需要登录的先填账号。
  Future<void> _addLan(MediaSource server) async {
    final needsLogin =
        server.provider.browserSignIn || server.provider.fields.isNotEmpty;
    final ok = needsLogin
        ? await showAddSourceSheet(
            context,
            server.provider,
            prefill: server.host,
          )
        : true;
    if (!mounted || ok != true) return;
    setState(() {
      _lan.remove(server);
      _sources.add(
        MediaSource(
          id: server.id,
          name: server.name,
          provider: server.provider,
          host: server.host,
          health: SourceHealth.syncing,
        ),
      );
    });
    if (!needsLogin) {
      showEchoToast(context, context.l10n.addedNamedItem(server.name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final groups = <SourceGroup, List<SourceProvider>>{};
    for (final p in widget.data.providers) {
      (groups[p.group] ??= []).add(p);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggerIn(
          order: 1,
          child: HubSection(
            top: 12,
            title: context.l10n.connectedSourceCount(_sources.length),
            trailing: Text(
              l10n.hubLibraryCache(l10n.trackCount(20298), '3.2 GB'),
              style: TextStyle(fontSize: 13, color: c.fg3),
            ),
            child: AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.emphasized,
              alignment: Alignment.topCenter,
              child: HubCard(
                children: [
                  for (final s in _sources)
                    HubRow(
                      key: ValueKey(s.id),
                      leading: ProviderMark(
                        mark: s.provider.mark,
                        hue: s.provider.hue,
                      ),
                      title: s.name,
                      subtitle:
                          '${s.provider.name} · ${s.summary ?? l10n.hubSourceReading}',
                      subtitleColor: s.health == SourceHealth.needsLogin
                          ? hubWarn
                          : null,
                      trailing: switch (s.health) {
                        SourceHealth.synced => Icon(
                          Icons.chevron_right_rounded,
                          color: c.fg3,
                        ),
                        SourceHealth.syncing => SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: c.fg2,
                          ),
                        ),
                        SourceHealth.needsLogin => const Icon(
                          Icons.error_outline_rounded,
                          color: hubWarn,
                          size: 20,
                        ),
                      },
                      onTap: () => s.health == SourceHealth.needsLogin
                          ? showAddSourceSheet(
                              context,
                              s.provider,
                              prefill: s.host,
                            )
                          : showEchoToast(
                              context,
                              context.l10n.openNamedItem(s.name),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_lan.isNotEmpty)
          StaggerIn(
            order: 2,
            child: HubSection(
              title: l10n.hubDiscoveredSources,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const StatusDot(color: hubOnline, pulse: true),
                  const SizedBox(width: 4),
                  Text(
                    l10n.hubAutoScan,
                    style: TextStyle(fontSize: 13, color: c.fg3),
                  ),
                ],
              ),
              child: HubCard(
                children: [
                  for (final s in _lan)
                    HubRow(
                      key: ValueKey(s.id),
                      leading: ProviderMark(
                        mark: s.provider.mark,
                        hue: s.provider.hue,
                      ),
                      title: s.name,
                      subtitle: '${s.provider.name} · ${s.host}',
                      trailing: HubButton(
                        label: context.l10n.add,
                        onTap: () => _addLan(s),
                      ),
                      onTap: () => _addLan(s),
                    ),
                ],
              ),
            ),
          ),
        StaggerIn(
          order: 3,
          child: HubSection(
            title: l10n.hubAddSource,
            footer: l10n.hubCredentialsStored,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, MapEntry(key: group, value: list))
                    in groups.entries.indexed) ...[
                  Padding(
                    padding: EdgeInsets.fromLTRB(4, i == 0 ? 0 : 14, 4, 8),
                    child: Text(
                      sourceGroupLabel(l10n, group),
                      style: TextStyle(fontSize: 12.5, color: c.fg3),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in list)
                        _ProviderChip(
                          provider: p,
                          onTap: () => showAddSourceSheet(context, p),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 轻量胶囊：小徽标 + 名称。说明放到添加弹层里。
class _ProviderChip extends StatelessWidget {
  const _ProviderChip({required this.provider, required this.onTap});
  final SourceProvider provider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      scale: .95,
      child: GlassCard(
        height: 38,
        padding: const EdgeInsets.fromLTRB(6, 0, 14, 0),
        radius: 99,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ProviderMark(mark: provider.mark, hue: provider.hue, size: 26),
            const SizedBox(width: 8),
            Text(
              provider.name,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: c.fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
