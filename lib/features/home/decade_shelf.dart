import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';

import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import 'home_feed.dart';
import '../../l10n/localization.dart';

/// 「按年代」：横向小卡，封面铺底加暗色渐变，左下角是年代和首数。
class DecadeShelf extends StatelessWidget {
  const DecadeShelf({super.key, required this.decades, required this.onTap});
  final List<FeedDecade> decades;
  final ValueChanged<FeedDecade> onTap;

  @override
  Widget build(BuildContext context) {
    if (!useTabletLandscape(context)) return _row(context, 132, 84);
    // 平板横屏铺满整行，卡片略高。
    return LayoutBuilder(
      builder: (context, box) => _row(
        context,
        fillRowExtent(box.maxWidth - 32, decades.length, min: 168, gap: 12),
        100,
        gap: 12,
      ),
    );
  }

  Widget _row(
    BuildContext context,
    double width,
    double height, {
    double gap = 10,
  }) {
    final scale = MediaQuery.textScalerOf(context);
    final lines =
        (scale.scale(17) * 1.3).ceil() + (scale.scale(12) * 1.3).ceil();
    return SizedBox(
      height: 14 + height.clamp(lines + 24.0, double.infinity),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        itemCount: decades.length,
        separatorBuilder: (_, _) => SizedBox(width: gap),
        itemBuilder: (context, i) {
          final d = decades[i];
          return Pressable(
            scale: .96,
            semanticLabel: context.l10n.itemSummary(
              d.label,
              context.l10n.trackCount(d.count),
            ),
            onTap: () => onTap(d),
            child: SizedBox(
              width: width,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CoverImage(d.cover, radius: 0, border: false),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0x99000000)],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              d.label,
                              maxLines: 1,
                              style: const TextStyle(
                                fontSize: 17,
                                height: 1.3,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.3,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                          Text(
                            context.l10n.trackCount(d.count),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.3,
                              color: Color(0xCCFFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
