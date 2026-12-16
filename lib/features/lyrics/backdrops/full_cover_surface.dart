import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/cover_crossfade.dart';
import '../lyrics_backdrop.dart';
import 'artwork_color_grid.dart';

class FullCoverSurface extends StatelessWidget {
  const FullCoverSurface({super.key, required this.scene});

  final LyricsBackdropScene scene;

  @override
  Widget build(BuildContext context) => CoverCrossfade(
    cover: scene.cover,
    duration: const Duration(milliseconds: 420),
    builder: (context, cover) => _FullCoverFrame(cover: cover, scene: scene),
  );
}

class _FullCoverFrame extends StatefulWidget {
  const _FullCoverFrame({required this.cover, required this.scene});

  final CoverArt cover;
  final LyricsBackdropScene scene;

  @override
  State<_FullCoverFrame> createState() => _FullCoverFrameState();
}

class _FullCoverFrameState extends State<_FullCoverFrame> {
  late final _samples = ArtworkColorGrid.load(widget.cover);
  late final _fallback = ArtworkColorGrid.fallback(widget.cover.hue);

  @override
  Widget build(BuildContext context) => FutureBuilder<ArtworkColorGrid?>(
    future: _samples,
    builder: (context, snapshot) {
      final grid = snapshot.data ?? _fallback;
      final top = _darken(grid.edge(top: true), .175);
      final controls = _darken(grid.edge(top: false), .12);
      final bottom = _darken(controls, controls.computeLuminance() * .72);
      final scene = widget.scene;
      return LayoutBuilder(
        builder: (context, bounds) {
          final w = bounds.maxWidth, h = bounds.maxHeight;
          final framed = !scene.split && w <= h * .72;
          final artworkTop = 0.0;
          final artworkHeight = framed ? math.min(w * 1.45, h * .66) : h;
          final art = CoverImage(widget.cover, radius: 0, border: false);
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: controls),
              if (framed)
                // 封面下方接一份上下翻转的倒影，整体重度模糊：接缝处颜色连续，
                // 控件区仍是这张封面的颜色和明暗，而不是一块纯色。
                ClipRect(
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(
                      sigmaX: 36,
                      sigmaY: 36,
                      tileMode: TileMode.mirror,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned(
                          top: artworkTop,
                          width: w,
                          height: artworkHeight,
                          child: art,
                        ),
                        Positioned(
                          top: artworkTop + artworkHeight,
                          width: w,
                          height: artworkHeight,
                          child: Transform.flip(flipY: true, child: art),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                top: artworkTop,
                width: w,
                height: artworkHeight,
                child: framed
                    // 清晰封面的下缘渐隐进模糊倒影，没有硬边。翻到歌词页时清晰封面
                    // 淡去，只留模糊底，字压在平静的颜色上。
                    ? ListenableBuilder(
                        listenable: scene.revealChanges ?? _never,
                        builder: (context, child) => Opacity(
                          opacity:
                              1 - (scene.reveal?.call() ?? 0).clamp(0.0, 1.0),
                          child: child,
                        ),
                        child: ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (rect) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Colors.white,
                              Color(0x00FFFFFF),
                            ],
                            stops: [0, .66, 1],
                          ).createShader(rect),
                          child: art,
                        ),
                      )
                    : art,
              ),
              IgnorePointer(
                child: CustomPaint(
                  painter: _CoverVeil(
                    scene: scene,
                    header: top,
                    controls: controls,
                    footer: bottom,
                    start: artworkTop,
                    height: artworkHeight,
                    framed: framed,
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

const Listenable _never = _Never();

class _Never implements Listenable {
  const _Never();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

Color _darken(Color color, double limit) {
  final luminance = color.computeLuminance();
  if (luminance <= limit) return color;
  final linear = color.withValues(colorSpace: ui.ColorSpace.extendedSRGB);
  // The fade is solved in linear light so the wash holds the cover hue.
  double decode(double x) =>
      x <= .04045 ? x / 12.92 : math.pow((x + .055) / 1.055, 2.4).toDouble();
  double encode(double x) =>
      x <= .0031308 ? 12.92 * x : 1.055 * math.pow(x, 1 / 2.4) - .055;
  final scale = limit / luminance;
  return Color.from(
    alpha: 1,
    red: encode(decode(linear.r) * scale),
    green: encode(decode(linear.g) * scale),
    blue: encode(decode(linear.b) * scale),
  );
}

class _CoverVeil extends CustomPainter {
  _CoverVeil({
    required this.scene,
    required this.header,
    required this.controls,
    required this.footer,
    required this.start,
    required this.height,
    required this.framed,
  }) : super(repaint: scene.revealChanges);

  final LyricsBackdropScene scene;
  final Color header, controls, footer;
  final double start, height;
  final bool framed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    double at(double fraction) => (start + height * fraction) / size.height;
    final rect = Offset.zero & size;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: framed
          ? [
              header.withValues(alpha: .5),
              header.withValues(alpha: 0),
              footer.withValues(alpha: 0),
              footer.withValues(alpha: .38),
              footer.withValues(alpha: .62),
              footer.withValues(alpha: .78),
            ]
          : [header, controls.withValues(alpha: .94), footer],
      stops: framed ? [0, at(.16), at(.5), at(.8), at(1.12), 1] : [0, .42, 1],
    );
    final paint = Paint()..shader = gradient.createShader(rect);
    canvas.drawRect(rect, paint);
    paint
      ..shader = null
      ..color = Colors.black.withValues(
        alpha: .66 * (scene.reveal?.call() ?? 1).clamp(0, 1),
      );
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(_CoverVeil old) => true;
}
