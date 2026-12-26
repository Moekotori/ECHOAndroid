import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design/colors.dart';
import '../design/echo_haptics.dart';
import '../design/echo_icons.dart';
import '../design/glass.dart';
import '../design/motion.dart';
import '../design/pressable.dart';
import '../design/single_pointer_guard.dart';
import '../design/theme_decor.dart';
import '../l10n/localization.dart';

/// 底部导航胶囊：4 个图标，选中项背后一块小胶囊带回弹滑到新位置。
///
/// 横向拖动可在标签间滑选：胶囊跟手，经过每个标签轻震一下，松手时切换。
/// 再点当前标签交给 [onReselect]。
class EchoNavBar extends StatefulWidget {
  const EchoNavBar({
    super.key,
    required this.index,
    required this.onSelect,
    this.onReselect,
    this.trailing,
  });
  final int index;
  final ValueChanged<int> onSelect;

  /// 点了已选中的标签（不含滑选松手）：外壳据此回到标签首页或滚回顶部。
  final ValueChanged<int>? onReselect;

  /// 标签之后的附加键，底部坞放入收起键。
  final Widget? trailing;

  static const height = 62.0;

  static final _items =
      <(String Function(AppLocalizations), Widget Function(Color))>[
        ((l) => l.home, (c) => EchoGlyph.echo(color: c, size: 24)),
        ((l) => l.library, (c) => EchoGlyph.library(color: c, size: 24)),
        ((l) => l.link, (c) => Icon(Icons.devices_rounded, color: c, size: 23)),
        (
          (l) => l.settings,
          (c) => Icon(Icons.settings_outlined, color: c, size: 24),
        ),
      ];

  @override
  State<EchoNavBar> createState() => _EchoNavBarState();
}

class _EchoNavBarState extends State<EchoNavBar> {
  /// 拖动中胶囊中心的横坐标；null 表示没在拖。
  double? _dragX;
  int? _hover;
  bool _cancelled = false;

  int _slotAt(double x, double slot) =>
      math.min(math.max((x / slot).floor(), 0), EchoNavBar._items.length - 1);

  void _dragTo(double x, double width) {
    final slot = width / EchoNavBar._items.length;
    final i = _slotAt(x, slot);
    if (i != (_hover ?? widget.index)) EchoHaptics.selectionClick(context);
    setState(() {
      _dragX = x.clamp(slot / 2, width - slot / 2);
      _hover = i;
    });
  }

  void _release({bool commit = false}) {
    final i = _hover;
    if (i == null) return;
    setState(() {
      _dragX = null;
      _hover = null;
    });
    if (commit && !_cancelled) widget.onSelect(i);
  }

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: EchoNavBar.height / 2,
      child: SizedBox(
        height: EchoNavBar.height,
        child: Row(
          children: [
            Expanded(child: _tabs(context)),
            ?widget.trailing,
            if (widget.trailing != null) const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  Widget _tabs(BuildContext context) {
    final l10n = context.l10n;
    final active = _hover ?? widget.index;
    final items = EchoNavBar._items;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final slot = width / items.length;
        const pillHeight = 40.0;
        final pillWidth = math.min(slot - 10, 60.0);
        final center = _dragX ?? slot * active + slot / 2;
        // 选中胶囊跟手，松开后回弹。
        Widget placed(Widget child) => AnimatedPositioned(
          duration: _dragX != null
              ? Duration.zero
              : Motion.of(context, const Duration(milliseconds: 480)),
          curve: Motion.springOf(context),
          left: (center - pillWidth / 2).clamp(4.0, width - 4 - pillWidth),
          top: (EchoNavBar.height - pillHeight) / 2,
          height: pillHeight,
          width: pillWidth,
          child: IgnorePointer(child: child),
        );
        // 已胜出的拖动识别器也可能在 PointerCancel 后触发 onEnd。
        return SinglePointerGuard(
          onBegin: () => _cancelled = false,
          onAbort: () => _cancelled = true,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (d) => _dragTo(d.localPosition.dx, width),
            onHorizontalDragUpdate: (d) => _dragTo(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) => _release(commit: true),
            onHorizontalDragCancel: () => _release(),
            child: Stack(
              children: [
                placed(
                  AnimatedScale(
                    scale: _dragX != null ? 1.06 : 1,
                    duration: Motion.of(context, Motion.fast),
                    curve: Motion.emphasized,
                    child: _Pill(radius: pillHeight / 2),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      Expanded(
                        child: Pressable(
                          scale: .86,
                          semanticLabel: items[i].$1(l10n),
                          onTap: () {
                            if (i == widget.index &&
                                widget.onReselect != null) {
                              widget.onReselect!(i);
                              return;
                            }
                            if (i != widget.index) {
                              EchoHaptics.selectionClick(context);
                            }
                            widget.onSelect(i);
                          },
                          child: Semantics(
                            selected: i == widget.index,
                            child: SizedBox.expand(
                              child: _NavItem(
                                icon: items[i].$2,
                                selected: i == active,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 当前标签的底：默认是淡淡的正文色；主题给了选中色就用它，
/// 带专属标记的主题铺 PC 端那条双色底带，并在下方画主题标记。
class _Pill extends StatelessWidget {
  const _Pill({required this.radius});
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final decor = c.decor;
    final pill = DecoratedBox(
      decoration: BoxDecoration(
        color: decor != null
            ? null
            : c.selection ?? c.fg.withValues(alpha: c.isDark ? .1 : .065),
        gradient: decor == null
            ? null
            : LinearGradient(colors: [decor.selected.$1, decor.selected.$2]),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    if (decor == null) return pill;
    return CustomPaint(foregroundPainter: _MarkPainter(decor), child: pill);
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.decor);
  final ThemeDecor decor;

  @override
  void paint(Canvas canvas, Size size) => paintThemeMark(
    canvas,
    decor.shape,
    decor.mark,
    center: size.width / 2,
    bottom: size.height - 2,
    scale: .7,
  );

  @override
  bool shouldRepaint(_MarkPainter old) => old.decor != decor;
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.selected});
  final Widget Function(Color) icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Center(
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: selected ? c.fg : c.fg3),
        duration: Motion.of(context, Motion.medium),
        builder: (context, color, _) => icon(color!),
      ),
    );
  }
}
