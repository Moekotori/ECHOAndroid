import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';

/// 横屏详情的封面边长：手机横屏压低，平板横屏放大。
double collectionArtworkSize(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * .32).clamp(
      78.0,
      isTabletLayout(context) ? 220.0 : 132.0,
    );

/// 横屏详情把封面和简介放在同一行，给下面的曲目多留一行空间。
class CollectionHeading extends StatelessWidget {
  const CollectionHeading({
    super.key,
    required this.landscape,
    required this.artwork,
    required this.summary,
    this.actions,
  });

  final bool landscape;
  final Widget artwork;
  final Widget summary;

  /// 平板横屏时放在简介下方的操作行（播放、随机等）；其他布局由页面自己放。
  final Widget? actions;

  /// 平板横屏：封面在左，简介和操作左对齐排在右边，像桌面端的专辑页。
  /// 页面据此把简介改成左对齐，并把操作行交给 [actions]。
  static bool leading(BuildContext context) => useTabletLandscape(context);

  @override
  Widget build(BuildContext context) => leading(context)
      ? Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          child: Row(
            children: [
              artwork,
              const SizedBox(width: 36),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    summary,
                    if (actions case final row?) ...[
                      const SizedBox(height: 22),
                      row,
                    ],
                  ],
                ),
              ),
            ],
          ),
        )
      : landscape
      ? Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isTabletLayout(context) ? 820 : 620,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  artwork,
                  Expanded(child: summary),
                ],
              ),
            ),
          ),
        )
      : Column(children: [artwork, summary]);
}
