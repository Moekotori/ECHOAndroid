import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'plugin_appearance_page.dart';
import 'plugin_config_sheet.dart';
import 'plugin_controller.dart';
import 'plugin_detail_page.dart';
import 'plugin_layout_page.dart';
import 'plugin_link_dialog.dart';
import 'plugin_scaffold.dart';
import 'plugin_sources_page.dart';
import 'plugin_widgets.dart';

enum _Add { package, link, example, source }

/// 插件管理：已安装的插件在最上面，下面是音源、外观、排列和配置的入口。
class PluginsPage extends StatelessWidget {
  const PluginsPage({super.key, this.onBack});
  final VoidCallback? onBack;

  Future<void> _add(BuildContext context, PluginController controller) async {
    final l = context.l10n;
    final picked = await showActionSheet<_Add>(
      context,
      title: l.pluginAdd,
      rows: [
        if (controller.scriptsAvailable)
          (_Add.package, Icons.folder_zip_outlined, l.pluginImportPackage),
        if (controller.scriptsAvailable)
          (_Add.link, Icons.link_rounded, l.pluginLinkInstall),
        (_Add.example, Icons.extension_outlined, l.pluginInstallExample),
        if (controller.scriptsAvailable)
          (_Add.source, Icons.music_note_outlined, l.pluginSourceExample),
      ],
    );
    if (picked == null || !context.mounted) return;
    await switch (picked) {
      _Add.package => pluginWork(context, controller.importPackage),
      _Add.link => _installLink(context, controller),
      _Add.example => pluginWork(
        context,
        controller.installExample,
        success: l.pluginExampleReady,
      ),
      _Add.source => pluginWork(
        context,
        controller.installSourceExample,
        success: l.pluginExampleReady,
      ),
    };
  }

  Future<void> _installLink(
    BuildContext context,
    PluginController controller,
  ) async {
    final runtime = controller.runtime;
    if (runtime == null) return;
    final installed = await showPluginLinkDialog(context, runtime);
    if (installed && context.mounted) {
      showEchoToast(context, context.l10n.pluginLinkInstalled);
    }
  }

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final l = context.l10n;
    final c = EchoColors.of(context);
    final plugins = controller.plugins;
    final sources = controller.sources.length;
    return PluginScaffold(
      title: l.plugins,
      onBack: onBack,
      slivers: [
        PluginBody(
          children: [
            PluginCard(
              inset: PluginTile.inset,
              children: [
                for (final plugin in plugins)
                  PluginRow(
                    key: ValueKey(plugin.id),
                    leading: PluginTile.letter(plugin.name),
                    label: plugin.name,
                    sub: plugin.error != null
                        ? l.pluginScriptError
                        : plugin.uiError != null
                        ? l.pluginInvalidUi
                        : plugin.summary,
                    subLines: 1,
                    value: plugin.enabled ? l.pluginOn : l.pluginOff,
                    valueColor: plugin.enabled ? c.fg2 : c.fg3,
                    chevron: true,
                    onTap: () =>
                        _push(context, PluginDetailPage(pluginId: plugin.id)),
                  ),
                PluginRow(
                  leading: const PluginTile.icon(Icons.add_rounded),
                  label: l.pluginAdd,
                  onTap: () => _add(context, controller),
                ),
              ],
            ),
            // 读取中、没有插件与已列出之间淡入淡出，高度一并过渡。
            Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: !controller.loaded
                  ? PluginFootnote(
                      l.pluginLoading,
                      key: const ValueKey('loading'),
                    )
                  : plugins.isEmpty
                  ? PluginFootnote(l.pluginEmpty, key: const ValueKey('empty'))
                  : const SizedBox(
                      key: ValueKey('list'),
                      width: double.infinity,
                    ),
            ),
            ExpandReveal(
              open: controller.failure != null,
              child: PluginFootnote(
                controller.failure == 'save'
                    ? l.pluginSaveError
                    : l.pluginError,
                color: EchoColors.danger,
              ),
            ),
            const SizedBox(height: 20),
            PluginCard(
              inset: PluginTile.inset,
              children: [
                if (controller.scriptsAvailable)
                  PluginRow(
                    leading: const PluginTile.icon(
                      Icons.library_music_outlined,
                    ),
                    label: l.pluginSources,
                    value: sources == 0 ? null : '$sources',
                    chevron: true,
                    onTap: () => openPluginSources(context),
                  ),
                PluginRow(
                  leading: const PluginTile.icon(Icons.palette_outlined),
                  label: l.pluginAppearance,
                  chevron: true,
                  onTap: () => _push(context, const PluginAppearancePage()),
                ),
                PluginRow(
                  leading: const PluginTile.icon(Icons.swap_vert_rounded),
                  label: l.pluginLayout,
                  chevron: true,
                  onTap: () => _push(context, const PluginLayoutPage()),
                ),
              ],
            ),
            const SizedBox(height: 20),
            PluginCard(
              children: [
                PluginRow(
                  label: l.pluginExportConfig,
                  trailing: Icon(Icons.copy_rounded, size: 18, color: c.fg3),
                  onTap: () => pluginWork(
                    context,
                    () => Clipboard.setData(
                      ClipboardData(text: controller.exportConfiguration()),
                    ),
                    success: l.pluginCopied,
                  ),
                ),
                PluginRow(
                  label: l.pluginImportConfig,
                  trailing: Icon(
                    Icons.content_paste_rounded,
                    size: 18,
                    color: c.fg3,
                  ),
                  onTap: () async {
                    final applied = await showPluginConfigSheet(
                      context,
                      controller,
                    );
                    if (applied && context.mounted) {
                      showEchoToast(context, l.pluginImported);
                    }
                  },
                ),
              ],
            ),
            if (!controller.scriptsAvailable)
              PluginFootnote(l.pluginPreviewNotice),
          ],
        ),
      ],
    );
  }
}
