import 'package:material_ui/material_ui.dart';

/// 矮而宽的窗口可以并排放置控件。先扣掉刘海和系统导航栏。
bool useLandscapeLayout(BuildContext context, {double minWidth = 0}) {
  final size = MediaQuery.sizeOf(context);
  final safe = MediaQuery.viewPaddingOf(context);
  return size.width > size.height && size.width - safe.horizontal >= minWidth;
}

/// 平板：短边至少 600 逻辑像素。
bool isTabletLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).shortestSide >= 600;

/// 平板横屏：导航竖放在左侧，播放页放大封面，首页推荐卡片加大。
bool useTabletLandscape(BuildContext context) =>
    isTabletLayout(context) && useLandscapeLayout(context);

/// 弹层保持可读行宽，旋转后也沿用相同上限。
const echoSheetConstraints = BoxConstraints(maxWidth: 620);

/// 纵屏沿用原有列数，宽布局按可用宽度继续增加列数。
int coverGridColumns(double width, double spacing, int minimum) =>
    ((width + spacing) / (160 + spacing)).ceil().clamp(minimum, 8);

/// 竖屏每列尽量保留七个标题字的宽度，窄屏大字时从三列降为两列。
/// 封面下方按实际字号补足高度，避免相邻两行卡片重叠。
Widget artworkGrid({
  Key? gridKey,
  required double mainAxisSpacing,
  required double crossAxisSpacing,
  required double childAspectRatio,
  required double captionHeight,
  required SliverChildDelegate delegate,
}) => SliverLayoutBuilder(
  builder: (context, constraints) {
    final wide = useLandscapeLayout(context);
    final minWidth = MediaQuery.textScalerOf(context).scale(13.5) * 7;
    final columns =
        ((constraints.crossAxisExtent + crossAxisSpacing) /
                (minWidth + crossAxisSpacing))
            .floor()
            .clamp(2, 3);
    SliverGridDelegate grid([double? extent]) => wide
        ? SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 160,
            mainAxisSpacing: mainAxisSpacing,
            crossAxisSpacing: crossAxisSpacing,
            childAspectRatio: childAspectRatio,
            mainAxisExtent: extent,
          )
        : SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: mainAxisSpacing,
            crossAxisSpacing: crossAxisSpacing,
            childAspectRatio: childAspectRatio,
            mainAxisExtent: extent,
          );
    final original = grid();
    final tile = original.getLayout(constraints).getGeometryForChildIndex(0);
    final minHeight = tile.crossAxisExtent + captionHeight;
    return SliverGrid(
      key: gridKey,
      gridDelegate: tile.mainAxisExtent < minHeight
          ? grid(minHeight)
          : original,
      delegate: delegate,
    );
  },
);

/// 平板横排里每项的宽度：项目放得下时平分整行，放不下时按最小宽度排，可横滑。
double fillRowExtent(
  double available,
  int count, {
  required double min,
  required double gap,
}) {
  final fit = ((available + gap) / (min + gap)).floor().clamp(1, 1 << 20);
  final n = count.clamp(1, fit);
  return (available - gap * (n - 1)) / n;
}

/// 页面内的两组区块共用一条纵向滚动轴，横屏空间足够时并排。
class LandscapeColumns extends StatelessWidget {
  const LandscapeColumns({super.key, required this.start, required this.end});

  final List<Widget> start;
  final List<Widget> end;

  /// 当前位置是否是并排时的右栏：右栏首个区块据此去掉顶部留白，与左栏标题对齐。
  static bool besideOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_EndColumn>() != null;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final sideBySide = useLandscapeLayout(context) && box.maxWidth >= 660;
      return Flex(
        direction: sideBySide ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: sideBySide
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.stretch,
        children: [
          for (final children in [start, end])
            Flexible(
              flex: sideBySide ? 1 : 0,
              fit: FlexFit.tight,
              child: _wrap(
                sideBySide && identical(children, end),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _wrap(bool beside, Widget child) =>
      beside ? _EndColumn(child: child) : child;
}

class _EndColumn extends InheritedWidget {
  const _EndColumn({required super.child});

  @override
  bool updateShouldNotify(_EndColumn oldWidget) => false;
}
