import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';
import 'plugin_appearance.dart';
import 'plugin_controller.dart';
import 'plugin_scaffold.dart';
import 'plugin_widgets.dart';

/// 选用插件提供的配色和歌词样式；每组第一项是回到常规设置。
class PluginAppearancePage extends StatelessWidget {
  const PluginAppearancePage({super.key, this.lyricsOnly = false});
  final bool lyricsOnly;

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final l10n = context.l10n;
    return PluginScaffold(
      title: lyricsOnly ? l10n.pluginLyricsAppearance : l10n.pluginAppearance,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        PluginBody(
          top: 0,
          children: [
            for (final kind in AppearanceKind.values)
              if (!lyricsOnly || kind != AppearanceKind.theme) ...[
                PluginHeading(_label(l10n, kind)),
                _AppearanceChoices(controller: controller, kind: kind),
              ],
            if (AppearanceKind.values.every(
              (kind) => controller.appearanceOptions(kind).isEmpty,
            ))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: PluginFootnote(l10n.pluginAppearanceEmpty),
              ),
          ],
        ),
      ],
    );
  }

  String _label(AppLocalizations l, AppearanceKind kind) => switch (kind) {
    AppearanceKind.theme => l.pluginAppPalette,
    AppearanceKind.lyricsStyle => l.lyricsStyle,
  };
}

class _AppearanceChoices extends StatelessWidget {
  const _AppearanceChoices({required this.controller, required this.kind});
  final PluginController controller;
  final AppearanceKind kind;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final active = controller.activeAppearance(kind);
    final selected = controller.selectedAppearance(kind);
    return PluginCard(
      children: [
        _option(
          title: l.pluginBuiltInAppearance,
          subtitle: selected != null && active == null
              ? l.pluginAppearanceFallback
              : null,
          current: active == null,
          onTap: () => controller.selectAppearance(kind, null),
        ),
        for (final entry in controller.appearanceOptions(kind))
          _option(
            title: entry.appearance.title,
            subtitle: entry.plugin.allows(kind.permission)
                ? entry.plugin.name
                : l.pluginPermissionNeeded,
            current:
                active != null &&
                controller.appearanceKey(active) ==
                    controller.appearanceKey(entry),
            onTap: entry.plugin.allows(kind.permission)
                ? () => controller.selectAppearance(
                    kind,
                    controller.appearanceKey(entry),
                  )
                : null,
          ),
      ],
    );
  }

  Widget _option({
    required String title,
    required bool current,
    String? subtitle,
    VoidCallback? onTap,
  }) => Semantics(
    selected: current,
    child: PluginRow(
      label: title,
      sub: subtitle,
      enabled: onTap != null,
      onTap: onTap ?? () {},
      trailing: _Check(shown: current),
    ),
  );
}

/// 当前项的对勾，选中时弹出来。
class _Check extends StatelessWidget {
  const _Check({required this.shown});
  final bool shown;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: shown ? 1 : .5,
    duration: Motion.of(context, Motion.medium),
    curve: Motion.springOf(context),
    child: AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: Motion.of(context, Motion.fast),
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Icon(
          Icons.check_rounded,
          size: 22,
          color: EchoColors.of(context).fg,
        ),
      ),
    ),
  );
}
