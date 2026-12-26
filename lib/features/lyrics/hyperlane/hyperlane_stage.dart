import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../l10n/localization.dart';
import '../../library/track.dart';
import '../lyrics_clock.dart';
import 'hyperlane_art.dart';
import 'hyperlane_caption.dart';
import 'hyperlane_frame.dart';
import 'hyperlane_look.dart';
import 'hyperlane_spectrum.dart';

/// 竖屏按可用高度分配封面、标题、当前句和频谱；横屏折光翻页的封面在右。
class HyperlaneStage extends StatelessWidget {
  const HyperlaneStage({
    super.key,
    required this.look,
    required this.ink,
    required this.frame,
    required this.track,
    required this.number,
    required this.clock,
    required this.onLyrics,
    required this.wide,
    required this.loading,
  });

  final HyperlaneLook look;
  final HyperlaneInk ink;
  final HyperlaneFrame frame;
  final Track track;
  final int number;
  final LyricsClock clock;
  final VoidCallback onLyrics;
  final bool wide, loading;

  @override
  Widget build(BuildContext context) {
    final mirror = look == HyperlaneLook.mirrorPulse;
    final sp = look == HyperlaneLook.hyperlaneSp;
    final flip = look == HyperlaneLook.prismFlip;
    final split = wide && !mirror;
    final center = !split && !sp;
    final hasLyrics = clock.lines.isNotEmpty;
    final cover = HyperlaneArt(
      look: look,
      trackId: track.id,
      cover: track.cover,
      frame: frame,
      ink: ink,
      wide: wide,
    );
    final identity = _Identity(
      track: track,
      center: center,
      look: look,
      number: number,
      ink: ink,
      wide: wide,
    );
    final caption = hasLyrics
        ? HyperlaneCaption(
            key: ObjectKey(clock),
            clock: clock,
            surface: ink.surface,
            center: center,
            onTap: onLyrics,
          )
        : const SizedBox.shrink();
    final meter = RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: HyperlaneSpectrum(look, ink, frame),
      ),
    );
    if (split) {
      final panel = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 40, child: identity),
          if (hasLyrics || loading) ...[
            const SizedBox(height: 5),
            Expanded(flex: 31, child: caption),
          ],
          Expanded(flex: hasLyrics || loading ? 29 : 42, child: meter),
        ],
      );
      return FractionallySizedBox(
        widthFactor: .92,
        heightFactor: .93,
        child: Row(
          children: [
            if (!flip) Expanded(flex: 45, child: cover),
            Expanded(flex: 55, child: panel),
            if (flip) Expanded(flex: 45, child: cover),
          ],
        ),
      );
    }
    Widget inset(Widget child) =>
        FractionallySizedBox(widthFactor: sp ? .86 : .87, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: mirror
              ? (wide ? 50 : 53)
              : sp
              ? 49
              : 50,
          child: cover,
        ),
        if (!wide) const SizedBox(height: 6),
        Expanded(
          flex: mirror
              ? 21
              : sp
              ? 18
              : 15,
          child: inset(identity),
        ),
        if (hasLyrics || loading) ...[
          SizedBox(height: wide ? 4 : 9),
          Expanded(flex: mirror ? 24 : 17, child: inset(caption)),
        ],
        if (!mirror)
          Expanded(
            flex: (hasLyrics || loading) ? (sp ? 16 : 13) : 23,
            child: inset(meter),
          ),
        if (mirror && !wide) const Spacer(flex: 5),
      ],
    );
  }
}

class _Identity extends StatelessWidget {
  const _Identity({
    required this.track,
    required this.center,
    required this.look,
    required this.number,
    required this.ink,
    required this.wide,
  });

  final Track track;
  final bool center, wide;
  final HyperlaneLook look;
  final HyperlaneInk ink;
  final int number;

  @override
  Widget build(BuildContext context) {
    final sp = look == HyperlaneLook.hyperlaneSp;
    final flip = look == HyperlaneLook.prismFlip;
    final title = track.title.isEmpty ? context.l10n.unknownTrack : track.title;
    final name = (sp || flip) && title.codeUnits.every((u) => u < 128)
        ? title.toUpperCase()
        : title;
    final align = center ? TextAlign.center : TextAlign.start;
    final star = look == HyperlaneLook.starflow;
    final artistColor = sp
        ? Color.lerp(ink.blue, Colors.white, .63)!
        : flip
        ? const Color(0xffd2dcff)
        : const Color(0xffeee8fa);
    return LayoutBuilder(
      builder: (context, box) {
        final size = (box.maxWidth * (center && wide ? .04 : .09)).clamp(
          24.0,
          38.0,
        );
        final short = box.maxHeight < 82;
        final heading = TextStyle(
          color: ink.surface.ink,
          height: 1.19,
          letterSpacing: star ? .22 : -.35,
          fontWeight: FontWeight.w800,
          fontStyle: flip ? FontStyle.italic : FontStyle.normal,
          shadows: const [
            Shadow(
              color: Color(0x500a0620),
              blurRadius: 10,
              offset: Offset(0, 2),
            ),
          ],
        );
        // 先为长曲名留出完整的两行，再由外层按高度缩放。用系统字体实测换行。
        var titleSize = size;
        if (name.length > 12) {
          final probe = TextPainter(
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: 2,
          );
          final base = DefaultTextStyle.of(context).style.merge(heading);
          for (final scale in [1.0, .88, .76, .66]) {
            titleSize = math.max(17, size * scale);
            probe.text = TextSpan(
              text: name,
              style: base.copyWith(fontSize: titleSize),
            );
            probe.layout(maxWidth: box.maxWidth);
            if (!probe.didExceedMaxLines) break;
          }
          probe.dispose();
        }
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: center ? Alignment.center : Alignment.centerLeft,
          child: SizedBox(
            width: box.maxWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sp || (wide && (star || flip) && box.maxHeight > 72))
                  Padding(
                    padding: EdgeInsets.only(bottom: short ? 4 : 7),
                    child: Row(
                      children: [
                        if (star)
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 14,
                            color: ink.gold,
                          )
                        else
                          for (final color
                              in flip
                                  ? [ink.blue, ink.violet, ink.pink]
                                  : [
                                      ink.blue,
                                      ink.blue.withValues(alpha: .66),
                                      ink.blue.withValues(alpha: .35),
                                    ])
                            Transform(
                              transform: Matrix4.skewX(-.42),
                              alignment: Alignment.center,
                              child: Container(
                                margin: const EdgeInsets.only(left: 3),
                                height: 10,
                                width: 5,
                                color: color,
                              ),
                            ),
                        const SizedBox(width: 9),
                        if (sp) ...[
                          Flexible(
                            child: Text(
                              'TRACK ${number.toString().padLeft(2, '0')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink.blue,
                                fontSize: 10,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Container(
                          width: box.maxWidth * (sp ? .38 : .22),
                          height: 1,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                (star ? ink.gold : ink.blue).withValues(
                                  alpha: .60,
                                ),
                                (star ? ink.gold : ink.blue).withValues(
                                  alpha: 0,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  name,
                  textAlign: align,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: heading.copyWith(fontSize: titleSize),
                ),
                if (track.artist.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: short ? 4 : 7),
                    child: Row(
                      mainAxisAlignment: center
                          ? MainAxisAlignment.center
                          : MainAxisAlignment.start,
                      children: [
                        if (sp) ...[
                          Icon(Icons.album_rounded, size: 16, color: ink.blue),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: align,
                            style: TextStyle(
                              fontSize: math.max(14, titleSize * .49),
                              height: 1.25,
                              fontWeight: FontWeight.w500,
                              letterSpacing: .32,
                              color: artistColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
