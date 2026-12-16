import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'plugin_config_sheet.dart';
import 'plugin_controller.dart';
import 'plugin_labels.dart';
import 'plugin_page.dart';
import 'plugin_parameter.dart';
import 'plugin_scaffold.dart';
import 'plugin_sources_page.dart';
import 'plugin_widgets.dart';

/// 单个插件：启用、权限、参数、它提供的页面，以及导出和删除。
class PluginDetailPage extends StatelessWidget {
  const PluginDetailPage({super.key, required this.pluginId});
  final String pluginId;

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final plugin = controller.find(pluginId);
    final l = context.l10n;
    final c = EchoColors.of(context);
    if (plugin == null) {
      return PluginScaffold(
        title: l.plugins,
        onBack: () => Navigator.pop(context),
        slivers: [
          PluginBody(top: 12, children: [PluginFootnote(l.pluginUnavailable)]),
        ],
      );
    }
    final pageAllowed = plugin.allows('ui.page');
    // 尚未授权的页面也列出来（变淡），让人知道启用后能打开什么。
    final opens = [
      for (final entry in controller.surfaces('page', includeUnavailable: true))
        if (entry.plugin.id == pluginId && !controller.hidden(entry))
          PluginRow(
            label: entry.surface.title,
            chevron: true,
            enabled: pageAllowed,
            onTap: () =>
                openPluginPage(context, pluginId, surfaceId: entry.surface.id),
          ),
      if (controller.scriptsAvailable && plugin.requested.contains('ui.page'))
        PluginRow(
          label: l.pluginScriptPage,
          chevron: true,
          enabled: pageAllowed,
          onTap: () => openPluginPage(context, pluginId),
        ),
      if (controller.scriptsAvailable &&
          plugin.requested.contains('source.provider'))
        PluginRow(
          label: l.pluginSourceOpen,
          chevron: true,
          enabled: plugin.providesSource,
          onTap: () => openPluginSources(context, pluginId: pluginId),
        ),
    ];
    return PluginScaffold(
      title: plugin.name,
      largeTitle: false,
      onBack: () => Navigator.pop(context),
      slivers: [
        PluginBody(
          top: 4,
          children: [
            _Header(plugin: plugin),
            const SizedBox(height: 22),
            PluginCard(
              children: [
                if (plugin.error != null) _Notice(l.pluginScriptError),
                if (plugin.uiError != null) _Notice(l.pluginInvalidUi),
                PluginSwitchRow(
                  label: l.pluginEnabled,
                  value: plugin.enabled,
                  onChanged: (v) =>
                      pluginWork(context, () => controller.enable(pluginId, v)),
                ),
              ],
            ),
            if (plugin.requested.isNotEmpty) ...[
              PluginHeading(l.pluginPermissions),
              PluginCard(
                children: [
                  for (final permission in plugin.requested)
                    PluginSwitchRow(
                      label: pluginPermissionLabel(l, permission),
                      value: plugin.grants.contains(permission),
                      onChanged: (v) => pluginWork(
                        context,
                        () => controller.grant(pluginId, permission, v),
                      ),
                    ),
                ],
              ),
              PluginFootnote(l.pluginPermissionsNote),
            ],
            if (plugin.mobile.settings.isNotEmpty) ...[
              PluginHeading(l.pluginParameters),
              PluginCard(
                children: [
                  for (final field in plugin.mobile.settings)
                    PluginParameter(plugin: plugin, field: field),
                ],
              ),
              PluginTextAction(
                label: l.pluginReset,
                onTap: () => controller.resetValues(pluginId),
              ),
            ],
            if (opens.isNotEmpty) ...[
              PluginHeading(l.pluginOpenPage),
              PluginCard(children: opens),
              if (!pageAllowed ||
                  plugin.requested.contains('source.provider') &&
                      !plugin.providesSource)
                PluginFootnote(l.pluginPermissionNeeded),
            ],
            const SizedBox(height: 28),
            PluginCard(
              children: [
                PluginRow(
                  label: l.pluginExportPackage,
                  enabled: controller.scriptsAvailable,
                  onTap: () => pluginWork(context, () async {
                    final exported = await controller.exportPackage(pluginId);
                    if (exported && context.mounted) {
                      showEchoToast(context, l.pluginExported);
                    }
                  }),
                ),
                PluginRow(
                  label: l.pluginDelete,
                  labelColor: EchoColors.danger,
                  onTap: () => _delete(context, controller, plugin.name),
                ),
              ],
            ),
            if (plugin.logs.isNotEmpty) ...[
              PluginHeading(l.pluginLogs),
              PluginCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: SelectableText(
                      plugin.logs.join('\n'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 18 / 12,
                        fontFamily: 'monospace',
                        color: c.fg2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }

  Future<void> _delete(
    BuildContext context,
    PluginController controller,
    String name,
  ) async {
    if (!await confirmPluginDelete(context, name) || !context.mounted) return;
    await pluginWork(context, () async {
      await controller.delete(pluginId);
      if (context.mounted) Navigator.of(context).pop();
    });
  }
}

/// 页首：插件名、版本与标识、一段简介。
class _Header extends StatelessWidget {
  const _Header({required this.plugin});
  final InstalledPlugin plugin;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            plugin.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 26,
              height: 32 / 26,
              fontWeight: FontWeight.w700,
              letterSpacing: -.4,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${plugin.version} · ${plugin.id}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 18 / 12.5,
              color: c.fg3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (plugin.summary.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              plugin.summary,
              style: TextStyle(fontSize: 14.5, height: 21 / 14.5, color: c.fg2),
            ),
          ],
        ],
      ),
    );
  }
}

/// 卡片顶部的一条状态说明，例如脚本已停止。
class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        height: 18 / 13,
        color: EchoColors.danger,
      ),
    ),
  );
}
