import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/cover_crossfade.dart';
import '../../../design/motion.dart';
import '../lyrics_backdrop.dart';

/// 放大、重度模糊的封面，再向下渐隐到底色。不铺满播放页的样式，封面页用这一层。
/// 换歌时新旧封面在模糊之前交叉淡入，和封面色同步过渡，只模糊一次。
class AmbientBackdrop extends LyricsBackdrop {
  const AmbientBackdrop();

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) {
    final c = scene.colors;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            left: -80,
            right: -80,
            top: -160,
            height: 900,
            child: Opacity(
              opacity: c.isDark ? .55 : .42,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 70, sigmaY: 70),
                child: CoverCrossfade(
                  cover: scene.cover,
                  duration: Motion.tint,
                  curve: Curves.easeInOutCubic,
                  builder: (context, cover) =>
                      CoverImage(cover, radius: 0, border: false),
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  c.bg.withValues(alpha: c.isDark ? .3 : .4),
                  c.bg.withValues(alpha: c.isDark ? .55 : .62),
                  c.bg.withValues(alpha: .86),
                  c.bg,
                ],
                stops: const [0, .45, .75, 1],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
