import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'colors.dart';
import 'motion.dart';
import 'pressable.dart';

/// 页内搜索的展开曲线：打开快出慢收，收起也是一开始就快速让位。
///
/// 动画只在渲染层生效：页头高度由 [FrostedHeaderDelegate.grow] 读取，
/// 搜索行用 [SearchRevealRow] 裁切，整个过程不重建页面和列表。
Animation<double> searchRevealCurve(AnimationController controller) =>
    CurvedAnimation(
      parent: controller,
      curve: Motion.emphasized,
      reverseCurve: Motion.emphasized.flipped,
    );

/// 按开关方向播放展开动画，时长遵循系统和设置里的动画偏好。
void playSearchReveal(
  BuildContext context,
  AnimationController controller, {
  required bool open,
}) {
  controller.duration = Motion.of(context, Motion.medium);
  open ? controller.forward() : controller.reverse();
}

/// 页头里的搜索行：高度随进度长出，搜索框从右侧搜索按钮处向左展开。
///
/// 每帧只改裁切和一个 [Align] 的高度系数：输入框不重排、不重绘（放在
/// [RepaintBoundary] 里），也不叠不透明度层，毛玻璃照常取到背景。
/// 一开始打开就挂载输入框，自动聚焦和键盘不必等动画；完全收起后卸下。
class SearchRevealRow extends StatefulWidget {
  const SearchRevealRow({
    super.key,
    required this.animation,
    required this.child,
  });

  /// 44 高的搜索框加下方 8 的留白。
  static const extent = 52.0;

  final Animation<double> animation;
  final Widget child;

  @override
  State<SearchRevealRow> createState() => _SearchRevealRowState();
}

class _SearchRevealRowState extends State<SearchRevealRow> {
  late bool _shown = widget.animation.status != AnimationStatus.dismissed;

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_status);
  }

  @override
  void didUpdateWidget(SearchRevealRow old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      old.animation.removeStatusListener(_status);
      widget.animation.addStatusListener(_status);
      _status(widget.animation.status);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_status);
    super.dispose();
  }

  void _status(AnimationStatus status) {
    final shown = status != AnimationStatus.dismissed;
    if (shown != _shown) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    return SizeTransition(
      sizeFactor: widget.animation,
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        height: SearchRevealRow.extent,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: ClipRRect(
            clipper: _GrowFromRight(widget.animation),
            child: RepaintBoundary(child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// 从右缘向左展开的圆角裁切，起点是搜索框宽度的三成。
class _GrowFromRight extends CustomClipper<RRect> {
  _GrowFromRight(this.progress) : super(reclip: progress);

  final Animation<double> progress;

  @override
  RRect getClip(Size size) => RRect.fromLTRBR(
    size.width * .7 * (1 - progress.value.clamp(0.0, 1.0)),
    0,
    size.width,
    size.height,
    const Radius.circular(14),
  );

  @override
  bool shouldReclip(_GrowFromRight old) => old.progress != progress;
}

/// 页头的搜索 / 关闭按钮：两枚图标旋转交叉过渡，只重建自己。
class SearchToggleButton extends StatelessWidget {
  const SearchToggleButton({
    super.key,
    required this.open,
    required this.onTap,
    required this.searchLabel,
    required this.closeLabel,
  });

  final ValueListenable<bool> open;
  final VoidCallback onTap;
  final String searchLabel, closeLabel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: open,
    builder: (context, open, _) => Pressable(
      scale: .86,
      onTap: onTap,
      semanticLabel: open ? closeLabel : searchLabel,
      child: SizedBox.square(
        dimension: 40,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          switchInCurve: Motion.emphasized,
          switchOutCurve: Motion.exit,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: RotationTransition(
              turns: Tween(begin: .75, end: 1.0).animate(animation),
              child: ScaleTransition(
                scale: Tween(begin: .5, end: 1.0).animate(animation),
                child: child,
              ),
            ),
          ),
          child: Icon(
            open ? Icons.close_rounded : Icons.search_rounded,
            key: ValueKey(open),
            size: 23,
            color: EchoColors.of(context).fg,
          ),
        ),
      ),
    ),
  );
}
