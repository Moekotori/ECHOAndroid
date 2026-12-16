import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/glass.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../l10n/localization.dart';

/// 长曲目列表右下角的玻璃小胶囊。
///
/// 「定位正在播放」在当前曲目滚出视野时出现，点按把它滚到可视区偏上处；
/// 「回到顶部」在下翻超过半屏后出现。两者都用不上时整块淡出。
/// 列表须是 [itemExtent] 等高行，[list] 挂在那条 sliver 上，用来读出它在
/// 滚动轴上的起点，所以列表上方的页头高度变化不需要另行告诉这里。
class ListJumpButtons extends StatefulWidget {
  const ListJumpButtons({
    super.key,
    required this.scroll,
    required this.list,
    required this.itemExtent,
    required this.current,
    this.reveal,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  final ScrollController scroll;
  final GlobalKey list;
  final double itemExtent;

  /// 正在播放的曲目在已载入行里的位置；不在或没有曲目时为 null。
  final int? current;

  /// 分页列表用：当前曲目可能在还没翻到的页里时提供，载入到找到为止，
  /// 返回它的位置（找不到返回 null）。
  final Future<int?> Function()? reveal;

  /// 吸顶页头、底部迷你条与底栏挡住的高度。
  final double topInset, bottomInset;

  @override
  State<ListJumpButtons> createState() => _ListJumpButtonsState();
}

class _ListJumpButtonsState extends State<ListJumpButtons> {
  bool _locate = false, _top = false, _busy = false;

  /// 整块淡出时保持最后显示的按钮，不在淡出途中先塌掉。
  bool _heldLocate = false, _heldTop = false;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_measure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void didUpdateWidget(ListJumpButtons old) {
    super.didUpdateWidget(old);
    if (old.scroll != widget.scroll) {
      old.scroll.removeListener(_measure);
      widget.scroll.addListener(_measure);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_measure);
    super.dispose();
  }

  /// 列表 sliver 在滚动轴上的起点；还没布局时为 null。
  double? get _listStart {
    final box = widget.list.currentContext?.findRenderObject();
    if (box is! RenderSliver || !box.attached || box.debugNeedsLayout) {
      return null;
    }
    return box.constraints.precedingScrollExtent;
  }

  void _measure() {
    if (!mounted || !widget.scroll.hasClients) return;
    final position = widget.scroll.position;
    if (!position.hasViewportDimension) return;
    final view = position.viewportDimension;
    final y = position.pixels;
    final top = y > view * .5;
    var locate = false;
    final start = _listStart;
    if (widget.current case final i? when start != null) {
      final rowTop = start + i * widget.itemExtent - y;
      final half = widget.itemExtent / 2;
      locate =
          rowTop + half < widget.topInset ||
          rowTop + half > view - widget.bottomInset;
    } else if (widget.current == null) {
      locate = widget.reveal != null;
    }
    if (locate != _locate || top != _top) {
      setState(() {
        _locate = locate;
        _top = top;
        if (locate || top) {
          _heldLocate = locate;
          _heldTop = top;
        }
      });
    }
  }

  Future<void> _scrollTo(double target) async {
    final position = widget.scroll.position;
    final y = target.clamp(0.0, position.maxScrollExtent);
    final view = position.viewportDimension;
    if (Motion.reduced(context)) {
      widget.scroll.jumpTo(y);
      return;
    }
    // 太远时先跳到目标附近一屏，再滑完最后一段，免得长距离滚动一闪而过。
    final distance = y - position.pixels;
    if (distance.abs() > view * 2.5) {
      widget.scroll.jumpTo(y - view * 1.2 * distance.sign);
    }
    await widget.scroll.animateTo(
      y,
      duration: const Duration(milliseconds: 520),
      curve: Motion.emphasized,
    );
  }

  Future<void> _goToCurrent() async {
    if (_busy) return;
    var index = widget.current;
    if (index == null) {
      final reveal = widget.reveal;
      if (reveal == null) return;
      setState(() => _busy = true);
      try {
        index = await reveal();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted || index == null) return;
      // 新读进来的行只改了行数、可视的行没变时，列表不一定重新排版，
      // 滚动范围还停在旧值；先让它重排一次再滚。
      widget.list.currentContext?.findRenderObject()?.markNeedsLayout();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final start = _listStart;
    if (start == null || !widget.scroll.hasClients) return;
    final view = widget.scroll.position.viewportDimension;
    final room = view - widget.topInset - widget.bottomInset;
    // 停在可视区上三分之一附近，上下都留着邻近的歌。
    await _scrollTo(
      start +
          index * widget.itemExtent -
          widget.topInset -
          (room - widget.itemExtent) * .35,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shown = _locate || _top;
    final duration = Motion.of(context, Motion.medium);
    Widget slot(bool visible, Widget child) => AnimatedSize(
      duration: duration,
      curve: Motion.emphasized,
      alignment: Alignment.bottomCenter,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: Motion.of(context, Motion.fast),
        child: visible ? child : const SizedBox(width: 44),
      ),
    );
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedSlide(
        offset: Offset(0, shown ? 0 : .3),
        duration: duration,
        curve: Motion.emphasized,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: duration,
          child: GlassSurface(
            radius: 22,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                slot(
                  shown ? _locate : _heldLocate,
                  EchoIconButton(
                    icon: Icons.my_location_rounded,
                    iconSize: 20,
                    size: 44,
                    label: l10n.locateNowPlaying,
                    onTap: _busy ? null : _goToCurrent,
                  ),
                ),
                slot(
                  shown ? _top : _heldTop,
                  EchoIconButton(
                    icon: Icons.vertical_align_top_rounded,
                    iconSize: 21,
                    size: 44,
                    label: l10n.backToTop,
                    onTap: () => unawaited(_scrollTo(0)),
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
