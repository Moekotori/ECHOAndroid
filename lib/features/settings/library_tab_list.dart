import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/echo_switch.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import '../library/library_tabs.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';
import 'settings_section.dart';

/// 设置「曲库」里的标签排列：按住左侧把手拖动排序，右侧开关决定曲库页是否显示。
/// 改动立即写进设置，曲库页随之更新。
class LibraryTabList extends StatelessWidget {
  const LibraryTabList({super.key});

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final s = SettingsScope.of(context);
    final layout = LibraryTabLayout.of(s);
    final tabs = layout.order;
    return ReorderableListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: tabs.length,
      onReorderStart: (_) => EchoHaptics.selectionClick(context),
      onReorderItem: (from, to) => s.setAll(layout.moved(from, to)),
      proxyDecorator: (child, _, _) => Material(
        color: c.surfaceHigh,
        elevation: 6,
        shadowColor: c.dockShadow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
      itemBuilder: (context, i) {
        final tab = tabs[i];
        return SettingRowFrame(
          key: ValueKey(tab),
          first: i == 0,
          inset: 50,
          child: _TabRow(
            index: i,
            label: tab.label(context.l10n),
            shown: layout.shown(tab),
            locked: !layout.canHide(tab),
            onToggle: () => s.setAll(layout.toggled(tab)),
          ),
        );
      },
    );
  }
}

class _TabRow extends StatelessWidget {
  const _TabRow({
    required this.index,
    required this.label,
    required this.shown,
    required this.locked,
    required this.onToggle,
  });

  final int index;
  final String label;
  final bool shown, locked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: locked ? null : onToggle,
      semanticLabel: label,
      child: SizedBox(
        height: 52,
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
                  semanticLabel: context.l10n.libraryTabDrag,
                ),
              ),
            ),
            Expanded(
              child: AnimatedOpacity(
                opacity: shown ? 1 : .45,
                duration: const Duration(milliseconds: 200),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, height: 22 / 16, color: c.fg),
                ),
              ),
            ),
            const SizedBox(width: 12),
            EchoSwitch(
              value: shown,
              onChanged: locked ? null : (_) => onToggle(),
              activeColor: settingsAccent(context),
            ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}
