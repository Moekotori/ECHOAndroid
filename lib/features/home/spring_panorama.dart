import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_crossfade.dart';
import '../../design/eq_bars.dart';
import '../../design/pressable.dart';
import '../../design/spring_chime/art.dart';
import '../../design/spring_chime/jacket.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../player/player_glyphs.dart';

/// PC 宽屏版的三层原画。人物按原比例靠右，纸纹铺满，左边独立排当前曲目。
class SpringPanorama extends StatelessWidget {
  const SpringPanorama({
    super.key,
    required this.scene,
    required this.onOpenPlayer,
  });
  final Widget scene;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return ColoredBox(
      color: c.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: AspectRatio(aspectRatio: 1536 / 824, child: scene),
          ),
          const IgnorePointer(
            child: SpringArt(
              'red-silk',
              night: 'indigo-silk',
              fit: BoxFit.fill,
            ),
          ),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: .575,
            child: _NowPlaying(onOpenPlayer: onOpenPlayer),
          ),
        ],
      ),
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.onOpenPlayer});
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final player = PlayerScope.of(context);
    final track = player.track;
    if (track == null) {
      return const FractionallySizedBox(
        widthFactor: .72,
        child: SpringArt('masthead'),
      );
    }
    final l = context.l10n;
    final accent = c.accent ?? c.fg;
    Widget action(
      String label,
      PlayerGlyphKind kind,
      VoidCallback? tap, {
      bool main = false,
    }) => Pressable(
      semanticLabel: label,
      onTap: tap,
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: main
            ? BoxDecoration(color: accent, shape: BoxShape.circle)
            : null,
        child: PlayerGlyph(
          kind,
          color: main
              ? c.bg
              : tap == null
              ? c.fg3
              : c.fg,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final side = box.maxHeight * .7;
        return Padding(
          padding: EdgeInsets.only(left: box.maxWidth * .055),
          child: Row(
            children: [
              Pressable(
                onTap: onOpenPlayer,
                semanticLabel: l.nowPlayingPage,
                child: SizedBox.square(
                  dimension: side,
                  child: SpringJacket(
                    frame: SpringFrame.current,
                    child: CoverCrossfade(
                      cover: track.cover,
                      duration: const Duration(milliseconds: 420),
                      builder: (context, cover) =>
                          CoverImage(cover, radius: 6, border: false),
                    ),
                  ),
                ),
              ),
              SizedBox(width: box.maxWidth * .04),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EqBars(
                          playing: player.playing,
                          color: accent,
                          size: const Size(14, 14),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            player.playing ? l.nowPlaying : l.paused,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: accent,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.fg,
                        fontSize: (side * .15).clamp(21.0, 31.0),
                        height: 1.22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        track.artist,
                        track.album,
                      ].where((s) => s.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.fg2, fontSize: 14),
                    ),
                    SizedBox(height: side * .08),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        action(
                          l.previousTrack,
                          PlayerGlyphKind.previous,
                          player.hasPrevious ? player.previous : null,
                        ),
                        const SizedBox(width: 6),
                        action(
                          player.playing ? l.pause : l.play,
                          player.playing
                              ? PlayerGlyphKind.pause
                              : PlayerGlyphKind.play,
                          player.toggle,
                          main: true,
                        ),
                        const SizedBox(width: 6),
                        action(
                          l.nextTrack,
                          PlayerGlyphKind.next,
                          player.hasNext ? player.next : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
