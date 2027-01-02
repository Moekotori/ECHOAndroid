import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/pressable.dart';
import '../../design/snap_physics.dart';
import 'home_feed.dart';

/// 推荐封面随视口缩放，始终为正方形。
class HeroShelf extends StatelessWidget {
  const HeroShelf({super.key, required this.mixes, required this.onTap});
  final List<HomeMix> mixes;
  final ValueChanged<HomeMix> onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (useTabletLandscape(context)) return _tablet(context, box);
      const gap = 10.0;
      final side = useLandscapeLayout(context, minWidth: 520)
          ? (MediaQuery.sizeOf(context).height * .44).clamp(148.0, 200.0)
          : ((box.maxWidth - 32 - gap) / 2).clamp(1.0, 200.0);
      return SizedBox(
        height: side + 12,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          physics: SnapScrollPhysics(extent: side + gap),
          itemCount: mixes.length,
          separatorBuilder: (_, _) => const SizedBox(width: gap),
          itemBuilder: (_, i) => SizedBox.square(
            dimension: side,
            child: _HeroCard(mix: mixes[i], onTap: () => onTap(mixes[i])),
          ),
        ),
      );
    },
  );

  /// 平板横屏把推荐排满一行：三张以内平分宽度成横幅，更多时露出下一张的边。
  Widget _tablet(BuildContext context, BoxConstraints box) {
    const gap = 14.0, inset = 16.0;
    final avail = box.maxWidth - inset * 2;
    final height = (MediaQuery.sizeOf(context).height * .34).clamp(
      200.0,
      260.0,
    );
    final count = mixes.length;
    final width = count <= 3
        ? (avail - gap * (count - 1)) / count.clamp(1, 3)
        : (avail - gap * 2) / 2.6;
    return SizedBox(
      height: height + 12,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(inset, 8, inset, 4),
        physics: count <= 3
            ? const NeverScrollableScrollPhysics()
            : SnapScrollPhysics(extent: width + gap),
        itemCount: count,
        separatorBuilder: (_, _) => const SizedBox(width: gap),
        itemBuilder: (_, i) => SizedBox(
          width: width,
          height: height,
          child: _HeroCard(
            mix: mixes[i],
            wide: true,
            onTap: () => onTap(mixes[i]),
          ),
        ),
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.mix, required this.onTap, this.wide = false});
  final HomeMix mix;
  final VoidCallback onTap;

  /// 平板横幅：字号和边距放大一档。
  final bool wide;

  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final resume = mix.resume;
    final spring = !wide && EchoColors.of(context).springChime;
    final edge = wide ? 22.0 : 14.0;
    final playInset = wide ? 18.0 : 12.0;
    return Pressable(
      onTap: onTap,
      semanticLabel: '${mix.kicker} ${mix.title}',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CoverImage(mix.cover, radius: 0, border: false),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xA8000000)],
                  stops: [.36, 1],
                ),
              ),
            ),
            if (resume != null)
              Positioned(
                right: playInset,
                top: playInset,
                child: _ResumeGlyph(size: wide ? 36 : 30),
              ),
            Positioned(
              left: edge,
              right: edge,
              bottom: edge,
              child: DefaultTextStyle(
                style: TextStyle(
                  color: white,
                  fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      mix.kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide ? 12.5 : 11,
                        fontWeight: FontWeight.w500,
                        color: Color(0xC7FFFFFF),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      mix.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide ? 24 : 18,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      mix.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: wide ? 13.5 : 12,
                        color: const Color(0xC7FFFFFF),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (resume != null) ...[
                      const SizedBox(height: 9),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: SizedBox(
                          height: 3,
                          child: LinearProgressIndicator(
                            value: resume.fraction,
                            backgroundColor: const Color(0x3DFFFFFF),
                            color: white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (spring)
              const Positioned(
                top: 6,
                left: 6,
                child: IgnorePointer(child: SpringArt('bell', width: 30)),
              ),
          ],
        ),
      ),
    );
  }
}

/// 续听卡右上角的播放标记：磨砂半透明圆底、细亮边、白色三角，压在封面上不抢标题。
class _ResumeGlyph extends StatelessWidget {
  const _ResumeGlyph({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ClipOval(
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0x38000000),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x4DFFFFFF), width: .8),
        ),
        // 三角形视觉重心偏左，右移一点才显得居中。
        padding: EdgeInsets.only(left: size * .06),
        child: Icon(
          Icons.play_arrow_rounded,
          size: size * .6,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    ),
  );
}
