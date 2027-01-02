import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/spring_chime/art.dart';
import '../design/echo_haptics.dart';
import '../design/echo_wordmark.dart';
import '../design/motion.dart';
import '../design/pressable.dart';
import '../l10n/localization.dart';

/// 侧栏里的一行：图标、名称，选中时铺一块浅底。
class SidebarEntry {
  const SidebarEntry({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final Widget Function(Color color) icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
}

/// 侧栏和底部播放栏共用的底色：浅色比页面略深一档，深色压暗一点。
Color tabletChromeColor(EchoColors c) => c.isDark
    ? Color.lerp(c.bg, const Color(0xFF000000), .32)!
    : Color.lerp(c.bg, c.surface, .62)!;

/// 平板横屏的左侧栏，结构跟 PC 端一致：标志与搜索、首页与曲库、分组入口，设置固定在底部。
class TabletSidebar extends StatelessWidget {
  const TabletSidebar({
    super.key,
    required this.main,
    required this.groups,
    required this.settings,
    required this.onSearch,
  });

  /// 不带分组标题的首段：首页、曲库等。
  final List<SidebarEntry> main;
  final List<(String, List<SidebarEntry>)> groups;
  final SidebarEntry settings;
  final VoidCallback onSearch;

  static const width = 232.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tabletChromeColor(c),
        image: c.springChime
            ? DecorationImage(
                image: AssetImage(
                  springAsset(c.isDark ? 'silk-night' : 'plum-paper'),
                ),
                fit: BoxFit.fill,
              )
            : null,
        border: Border(right: BorderSide(color: c.line)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12 + pad.left, pad.top + 14, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 0, 18),
              child: Align(
                alignment: Alignment.centerLeft,
                child: EchoWordmark(
                  color: c.springChime && !c.isDark ? c.accent! : c.fg,
                  height: 17,
                ),
              ),
            ),
            if (c.springChime && MediaQuery.sizeOf(context).height >= 580)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: SpringArt('masthead', height: 58),
              ),
            _Search(onTap: onSearch),
            const SizedBox(height: 14),
            for (final row in main) _Row(entry: row),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                primary: false,
                children: [
                  for (final (title, rows) in groups)
                    if (rows.isNotEmpty) ...[
                      _GroupTitle(title),
                      for (final row in rows) _Row(entry: row),
                      const SizedBox(height: 14),
                    ],
                ],
              ),
            ),
            Container(height: 1, color: c.line),
            const SizedBox(height: 8),
            _Row(entry: settings),
          ],
        ),
      ),
    );
  }
}

class _Search extends StatelessWidget {
  const _Search({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .98,
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: c.isDark ? .05 : .035),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.line),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 17, color: c.fg3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                context.l10n.search,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: c.fg3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, color: EchoColors.of(context).fg3),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.entry});
  final SidebarEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final on = entry.selected;
    final decor = c.decor;
    final ink = on ? (c.accent ?? c.fg) : c.fg2;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Pressable(
        scale: .98,
        onTap: () {
          if (!on) EchoHaptics.selectionClick(context);
          entry.onTap();
        },
        child: Semantics(
          selected: on,
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.fast),
            curve: Motion.emphasized,
            height: 40,
            padding: const EdgeInsets.only(left: 6, right: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: !on || decor != null
                  ? const Color(0x00000000)
                  : c.selection ?? c.fg.withValues(alpha: c.isDark ? .09 : .06),
              gradient: on && decor != null
                  ? LinearGradient(
                      colors: [decor.selected.$1, decor.selected.$2],
                    )
                  : null,
            ),
            child: Row(
              children: [
                SizedBox(width: 28, child: Center(child: entry.icon(ink))),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                      color: on ? c.fg : c.fg2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
