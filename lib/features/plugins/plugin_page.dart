import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';
import 'plugin_scaffold.dart';
import 'plugin_surface.dart';
import 'plugin_widgets.dart';

void openPluginPage(
  BuildContext context,
  String pluginId, {
  String? surfaceId,
}) {
  final controller = PluginScope.read(context);
  if (controller.find(pluginId)?.allows('ui.page') != true) return;
  if (surfaceId == null) {
    unawaited(controller.openPage(pluginId).catchError((Object _) {}));
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PluginPage(pluginId: pluginId, surfaceId: surfaceId),
    ),
  );
}

class PluginPage extends StatelessWidget {
  const PluginPage({super.key, required this.pluginId, this.surfaceId});
  final String pluginId;
  final String? surfaceId;
  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final plugin = controller.find(pluginId);
    final allowed = plugin?.allows('ui.page') == true;
    final surface = plugin?.mobile.surfaces
        .where((s) => s.id == surfaceId && s.slot == 'page')
        .firstOrNull;
    return PluginScaffold(
      title:
          surface?.title ??
          plugin?.page?['title'] as String? ??
          plugin?.name ??
          context.l10n.plugins,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        PluginBody(
          top: 16,
          children: [
            if (!allowed || surfaceId != null && surface == null)
              PluginFootnote(context.l10n.pluginUnavailable)
            else if (surface != null)
              PluginSurfaceView(pluginId: pluginId, surfaceId: surface.id)
            else
              for (final raw in plugin?.page?['items'] as List? ?? [])
                _ScriptItem(
                  pluginId: pluginId,
                  item: Map<String, Object?>.from(raw as Map),
                ),
          ],
        ),
      ],
    );
  }
}

/// 脚本页面里的一项：一段文字、一个操作，或一组列表行。
class _ScriptItem extends StatelessWidget {
  const _ScriptItem({required this.pluginId, required this.item});
  final String pluginId;
  final Map<String, Object?> item;
  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: switch (item['type']) {
        'text' => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            item['text'] as String,
            style: TextStyle(fontSize: 15, height: 22 / 15, color: c.fg),
          ),
        ),
        'button' => PluginCard(
          children: [
            PluginRow(
              label: item['label'] as String,
              onTap: () => unawaited(
                PluginScope.read(context)
                    .scriptAction(pluginId, item['id'] as String)
                    .catchError((Object _) {}),
              ),
            ),
          ],
        ),
        'list' => PluginCard(
          children: [
            for (final row in item['rows'] as List)
              PluginRow(
                label: (row as Map)['title'] as String,
                sub: switch (row['subtitle']) {
                  final String sub when sub.isNotEmpty => sub,
                  _ => null,
                },
              ),
          ],
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}
