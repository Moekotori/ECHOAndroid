import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';
import '../../../design/cover_crossfade.dart';
import '../../../design/motion.dart';
import '../../../design/pressable.dart';
import '../../../l10n/localization.dart';
import '../../settings/settings_controller.dart';
import 'hyperlane_frame.dart';
import 'hyperlane_halo.dart';
import 'hyperlane_look.dart';
import 'hyperlane_spectrum.dart';

/// 镜面频谱和侧边电平表都以封面的实际边长定位。
class HyperlaneArt extends StatelessWidget {
  const HyperlaneArt({
    super.key,
    required this.look,
    required this.cover,
    required this.ink,
    required this.frame,
    this.wide = false,
    this.trackId,
  });

  final HyperlaneLook look;
  final CoverArt cover;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final bool wide;
  final String? trackId;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final sp = look == HyperlaneLook.hyperlaneSp;
      final mirror = look == HyperlaneLook.mirrorPulse;
      final prism = look == HyperlaneLook.prismFlip;
      final (portraitWidth, wideWidth) = switch (look) {
        HyperlaneLook.hyperlaneSp => (.71, .80),
        HyperlaneLook.starflow => (.585, .83),
        HyperlaneLook.prismFlip => (.56, .73),
        HyperlaneLook.mirrorPulse => (.42, .24),
      };
      final edge = math.min(
        box.maxWidth * (wide ? wideWidth : portraitWidth),
        box.maxHeight * (prism ? .80 : .93),
      );
      if (edge <= 0) return const SizedBox.shrink();
      final radius = prism ? 0.0 : edge * (sp ? .006 : .035);
      // 手机横竖屏切换时共用一档封面，避免降到小图后重新解码，闪出占位色。
      // 样式卡片仍按自身尺寸请求。
      final printEdge = trackId == null
          ? edge
          : math.max(
              edge,
              MediaQuery.sizeOf(context).shortestSide * portraitWidth,
            );
      final coverImage = FittedBox(
        child: SizedBox.square(
          dimension: printEdge,
          child: CoverCrossfade(
            cover: cover,
            builder: (_, art) => CoverImage(
              art,
              radius: radius * printEdge / edge,
              border: !prism,
            ),
          ),
        ),
      );
      final jacket = SizedBox.square(
        dimension: edge,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: prism
                ? null
                : [
                    BoxShadow(
                      color: ink.surface.accent.withValues(alpha: .23),
                      blurRadius: edge * .16,
                    ),
                    BoxShadow(
                      color: const Color(0x90000012),
                      blurRadius: edge * .095,
                      offset: Offset(0, edge * .045),
                    ),
                  ],
          ),
          child: prism
              ? _PrismJacket(
                  key: ValueKey(trackId ?? cover),
                  ink: ink,
                  child: coverImage,
                )
              : RepaintBoundary(
                  child: ValueListenableBuilder(
                    valueListenable: frame.lift,
                    child: coverImage,
                    builder: (_, lift, child) => Transform.scale(
                      scale: 1 + lift * (sp ? .016 : .009),
                      child: child,
                    ),
                  ),
                ),
        ),
      );
      if (sp) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (trackId == null)
              jacket
            else
              Pressable(
                scale: .98,
                semanticLabel: context.l10n.lyricsHyperlaneSwitch,
                onTap: () {
                  final settings = SettingsScope.read(context);
                  const key = HyperlaneSpMode.key;
                  final mode = HyperlaneSpMode.parse(settings.text(key));
                  settings.set(key, mode.next.name);
                },
                child: jacket,
              ),
            SizedBox(width: edge * .052),
            SizedBox(
              width: edge * .10,
              height: edge,
              child: Column(
                children: [
                  Expanded(
                    flex: 39,
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: edge * .05),
                      child: FittedBox(
                        child: Text(
                          'L\nE\nV\nE\nL\nS',
                          semanticsLabel: 'LEVELS',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            height: 1.24,
                            color: ink.blue,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 61,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: HyperlaneSpectrum(
                          look,
                          ink,
                          frame,
                          spine: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }
      return Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (!wide && (mirror || look == HyperlaneLook.starflow))
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: HyperlaneHalo(look, ink, frame, edge),
                ),
              ),
            ),
          if (mirror)
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: HyperlaneSpectrum(look, ink, frame, coverEdge: edge),
                ),
              ),
            ),
          Center(
            child: Transform.translate(
              offset: Offset(prism ? edge * .048 : 0, 0),
              child: jacket,
            ),
          ),
        ],
      );
    },
  );
}

class _PrismJacket extends StatefulWidget {
  const _PrismJacket({super.key, required this.ink, required this.child});
  final HyperlaneInk ink;
  final Widget child;

  @override
  State<_PrismJacket> createState() => _PrismJacketState();
}

/// 手机上点按翻开印片，再点合上。命中区域不随翻转收窄，半途可以反向。
class _PrismJacketState extends State<_PrismJacket>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final _turn = AnimationController(vsync: this);

  void _toggle() {
    _turn.duration = Motion.of(context, const Duration(milliseconds: 340));
    setState(() => _open = !_open);
    _open ? _turn.forward() : _turn.reverse();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget sheet(Widget child, Color edge) => Container(
      decoration: const BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Color(0x6608001a),
            blurRadius: 16,
            offset: Offset(1, 7),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(width: 1, color: edge),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0x37ffffff),
            Color(0x00ffffff),
            Color(0x00ffffff),
            Color(0x14ffffff),
          ],
          stops: [0, .23, .89, 1],
        ),
      ),
      child: child,
    );
    Widget underprint(Color tint) => sheet(
      Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          ColoredBox(color: tint.withValues(alpha: .49)),
        ],
      ),
      Color.lerp(tint, Colors.white, .58)!,
    );
    final layers = Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        for (final (x, y, angle, tint) in [
          (-.082, -.014, -.155, widget.ink.blue),
          (-.031, .019, -.041, widget.ink.pink),
        ])
          FractionalTranslation(
            translation: Offset(x, y),
            child: Transform.rotate(angle: angle, child: underprint(tint)),
          ),
      ],
    );
    final face = RepaintBoundary(
      child: sheet(widget.child, const Color(0xd4ffffff)),
    );
    final prints = RepaintBoundary(child: layers);
    final calm = MotionPreference.calmOf(context);
    return Semantics(
      button: true,
      toggled: _open,
      label: context.l10n.lyricsFlipCover,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: AnimatedBuilder(
          animation: _turn,
          builder: (context, _) {
            final t = _turn.value;
            final turn = t * t * (3 - 2 * t);
            final shine = math.sin(math.pi * turn);
            final x = turn * 3 - 1.5;
            return Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                if (turn < 1)
                  Opacity(
                    key: const ValueKey('layers'),
                    opacity: 1 - turn,
                    child: prints,
                  ),
                if (turn > 0 || calm)
                  FractionalTranslation(
                    key: const ValueKey('open'),
                    translation: Offset(-.048 * turn, 0),
                    child: Opacity(
                      opacity: calm ? 1 : math.min(1.0, turn * 2),
                      child: Transform.scale(
                        scale: calm ? 1 + .09 * turn : .981 + .109 * turn,
                        child: Transform.rotate(
                          angle: calm ? .089 * (1 - turn) : 0,
                          child: face,
                        ),
                      ),
                    ),
                  ),
                if (turn < 1 && !calm)
                  Transform.rotate(
                    key: const ValueKey('print'),
                    angle: .089,
                    child: Transform(
                      alignment: Alignment.centerLeft,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, -.00045)
                        ..rotateY(-math.pi / 2 * turn),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          face,
                          if (turn > 0)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment(x - .68, -.18),
                                  end: Alignment(x + .68, .18),
                                  colors: [
                                    const Color(0x00ffffff),
                                    Colors.white.withValues(alpha: .38 * shine),
                                    const Color(0x00ffffff),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
