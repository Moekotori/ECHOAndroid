import 'package:material_ui/material_ui.dart';

import '../../../design/colors.dart';
import '../../../design/spring_chime/art.dart';
import '../lyrics_surface.dart';
import '../lyrics_backdrop.dart';

/// 花火小夜曲。保留河岸与两侧梅枝，文字区由原画的留白承托。
class SpringChimeBackdrop extends LyricsBackdrop {
  const SpringChimeBackdrop();

  @override
  bool get coversPlayer => true;

  @override
  LyricsSurface surface(EchoColors colors, double hue) => LyricsSurface(
    ink: colors.isDark ? const Color(0xffffd397) : colors.tintInk(hue),
    dim: colors.fg,
    accent: colors.tintInk(hue),
  );

  @override
  Widget build(BuildContext context, LyricsBackdropScene scene) {
    final dark = scene.colors.isDark;
    final bg = scene.colors.bg;
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final asset = springAsset(
                  dark ? 'lantern-river' : 'dawn-river',
                );
                if (box.maxWidth >= box.maxHeight * 1.28) {
                  return Image.asset(
                    asset,
                    fit: BoxFit.fill,
                    excludeFromSemantics: true,
                  );
                }
                // 原图是 16:9。竖屏保留完整宽度，梅枝和河岸等比贴边，
                // 用取自天空的颜色接合中段，避免把落梅和灯光拉成长线。
                final sky = dark
                    ? const Color(0xff1b183f)
                    : const Color(0xfffdf0ea);
                final glow = dark
                    ? const Color(0xff40294f)
                    : const Color(0xffffdfda);
                final height = (box.maxWidth * .32).clamp(
                  0.0,
                  box.maxHeight * .5,
                );
                Widget landscape(Alignment edge) => Align(
                  alignment: edge,
                  child: SizedBox(
                    width: box.maxWidth,
                    height: height,
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) => LinearGradient(
                        begin: edge,
                        end: -edge,
                        stops: const [0, .52, 1],
                        colors: const [
                          Color(0xffffffff),
                          Color(0xffffffff),
                          Color(0x00ffffff),
                        ],
                      ).createShader(bounds),
                      child: ClipRect(
                        child: Image.asset(
                          asset,
                          alignment: edge,
                          fit: BoxFit.fitWidth,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                );
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(.88, .18),
                          radius: .98,
                          colors: [glow, sky],
                        ),
                      ),
                    ),
                    landscape(Alignment.topCenter),
                    landscape(Alignment.bottomCenter),
                  ],
                );
              },
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bg.withValues(alpha: .35),
                    bg.withValues(alpha: .05),
                    bg.withValues(alpha: .08),
                    bg.withValues(alpha: .46),
                  ],
                  stops: const [0, .15, .78, 1],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
