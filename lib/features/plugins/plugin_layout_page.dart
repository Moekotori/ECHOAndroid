import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/glass.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';
import 'plugin_labels.dart';
import 'plugin_scaffold.dart';
import 'plugin_widgets.dart';

/// 组件排列：首页、播放器和独立页面里的组件，按住左侧把手拖动排序，开关控制显示。
class PluginLayoutPage extends StatelessWidget {
  const PluginLayoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final l = context.l10n;
    final slots = [
      for (final slot in ['home', 'player', 'page'])
        if (controller.orderedComponents(slot).isNotEmpty) slot,
    ];
    return PluginScaffold(
      title: l.pluginLayout,
      onBack: () => Navigator.pop(context),
      slivers: [
        PluginBody(
          top: 0,
          children: [
            if (slots.isNotEmpty) PluginFootnote(l.pluginLayoutHint),
            for (final slot in slots)
              _ComponentGroup(controller: controller, slot: slot),
            if (slots.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: PluginFootnote(l.pluginNoComponents),
              ),
          ],
        ),
      ],
    );
  }
}

class _ComponentGroup extends StatelessWidget {
  const _ComponentGroup({required this.controller, required this.slot});
  final PluginController controller;
  final String slot;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final entries = {
      for (final entry in controller.surfaces(slot, includeUnavailable: true))
        controller.surfaceKey(entry): entry,
    };
    final titles = {
      if (slot == 'home')
        for (final section in controller.homeSections)
          section.key: section.label(l),
      for (final entry in entries.entries) entry.key: entry.value.surface.title,
    };
    final keys = controller.orderedComponents(slot);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PluginHeading(pluginSlotLabel(l, slot)),
        GlassCard(
          radius: 20,
          clip: true,
          child: ReorderableListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: keys.length,
            onReorderItem: (from, to) =>
                controller.reorderComponent(slot, from, to),
            proxyDecorator: (child, _, _) => Material(
              color: c.surfaceHigh,
              elevation: 6,
              shadowColor: c.dockShadow,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
            itemBuilder: (context, i) {
              final key = keys[i];
              final entry = entries[key];
              return Column(
                key: ValueKey(key),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i > 0) const PluginDivider(inset: 50),
                  _ComponentRow(
                    index: i,
                    title: titles[key]!,
                    sub: entry == null
                        ? null
                        : entry.plugin.allows(entry.surface.permission)
                        ? entry.plugin.name
                        : l.pluginPermissionNeeded,
                    visible: !controller.componentHidden(key),
                    onVisible: (v) => controller.setComponentHidden(key, !v),
                  ),
                ],
              );
            },
          ),
        ),
        if (slot == 'home') _HomeReset(controller: controller),
      ],
    );
  }
}

class _HomeReset extends StatefulWidget {
  const _HomeReset({required this.controller});
  final PluginController controller;

  @override
  State<_HomeReset> createState() => _HomeResetState();
}

class _HomeResetState extends State<_HomeReset> {
  VoidCallback? _undo;

  @override
  void didUpdateWidget(_HomeReset oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        widget.controller.hasHomeLayoutChanges) {
      _undo = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final undo = _undo;
    if (undo != null) {
      return PluginTextAction(
        label: context.l10n.pluginUndoLayout,
        onTap: () {
          undo();
          setState(() => _undo = null);
        },
      );
    }
    if (!widget.controller.hasHomeLayoutChanges) return const SizedBox.shrink();
    return PluginTextAction(
      label: context.l10n.pluginResetHome,
      onTap: () {
        final restore = widget.controller.resetHomeLayout();
        setState(() => _undo = restore);
      },
    );
  }
}

class _ComponentRow extends StatelessWidget {
  const _ComponentRow({
    required this.index,
    required this.title,
    required this.sub,
    required this.visible,
    required this.onVisible,
  });
  final int index;
  final String title;
  final String? sub;
  final bool visible;
  final ValueChanged<bool> onVisible;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: SizedBox(
              width: 50,
              height: 52,
              child: Icon(
                Icons.drag_handle_rounded,
                size: 20,
                color: c.fg3,
                semanticLabel: l.pluginLayout,
              ),
            ),
          ),
          Expanded(
            child: ExcludeSemantics(
              child: PressHighlight(
                onTap: () => onVisible(!visible),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : .45,
                    duration: const Duration(milliseconds: 200),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            height: 22 / 16,
                            color: c.fg,
                          ),
                        ),
                        if (sub case final sub?)
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              color: c.fg2,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            label: [title, ?sub, l.pluginVisible].join(' · '),
            child: EchoSwitch(
              value: visible,
              onChanged: onVisible,
              activeColor: pluginAccent(context),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}
