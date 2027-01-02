import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_clock.dart';
import 'cover_lyric_caption.dart';
import 'hold_scrub.dart';
import 'player_controller.dart';
import 'player_glyphs.dart';

TextStyle _mono(Color color, {double size = 8.5, double spacing = 1.4}) =>
    TextStyle(
      fontWeight: FontWeight.w500,
      fontSize: size,
      letterSpacing: spacing,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// 「字排海报」封面页下的歌词带：细线、行号，当前句用大字，下一句淡显。
class PosterCoverLyrics extends StatelessWidget {
  const PosterCoverLyrics({
    super.key,
    required this.lines,
    required this.clock,
    required this.onTap,
  });

  static const height = 84.0;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      semanticLabel: context.l10n.lyrics,
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.fg)),
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: clock,
            builder: (context, current, _) {
              final line = current < 0 ? null : lines.elementAtOrNull(current);
              final now = line?.text ?? '';
              final next = current + 1 < lines.length
                  ? lines[current + 1].text
                  : '';
              final preview = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedSwitcher(
                    duration: Motion.of(
                      context,
                      const Duration(milliseconds: 420),
                    ),
                    switchInCurve: Motion.emphasized,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, .3),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    layoutBuilder: (current, previous) => Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: [...previous, ?current],
                    ),
                    child: Text.rich(
                      key: ValueKey((current, now)),
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '“',
                            style: TextStyle(color: (c.accent ?? c.fg)),
                          ),
                          TextSpan(text: now.isEmpty ? '♪' : now),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 22,
                        height: 1.2,
                        color: c.fg,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 12,
                      top: 3,
                    ),
                    child: Text(
                      next,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        color: c.fg.withValues(alpha: .45),
                      ),
                    ),
                  ),
                ],
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Row(
                      children: [
                        Text(
                          'LYRIC · L.${(current + 1).toString().padLeft(2, '0')}'
                          ' / ${lines.length}',
                          textScaler: TextScaler.noScaling,
                          style: _mono(c.fg2),
                        ),
                        const Spacer(),
                        Text(
                          '↳ ${context.l10n.lyrics}',
                          textScaler: TextScaler.noScaling,
                          style: _mono(c.fg2, spacing: 1),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: line == null
                        ? preview
                        : CoverLyricCaption(
                            line: line,
                            clock: clock,
                            compact: preview,
                            previewRows: 2,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 22,
                              height: 1.2,
                              color: c.fg,
                            ),
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 播控条：墨线框成三格，中间一格墨底大字写播放状态。
class PosterTransport extends StatelessWidget {
  const PosterTransport({
    super.key,
    required this.player,
    required this.badge,
    this.onScrub,
  });

  final PlayerController player;

  /// 中间格右上角的格式，例如 `FLAC 24/96`。
  final String badge;
  final VoidCallback? onScrub;

  static const _border = 1.5;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final playing = player.playing || player.buffering;
    final side = BorderSide(color: c.fg, width: _border);

    Widget skip(bool forward) => HoldScrub(
      player: player,
      forward: forward,
      onSeek: onScrub,
      child: Pressable(
        scale: .94,
        semanticLabel: forward ? l10n.nextTrack : l10n.previousTrack,
        onTap: () {
          EchoHaptics.selectionClick(context);
          forward ? player.next() : player.previous();
        },
        child: ColoredBox(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 7, 9, 6),
            child: Column(
              crossAxisAlignment: forward
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  forward ? 'NEXT ▸' : '◂ PREV',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  textScaler: TextScaler.noScaling,
                  style: _mono(c.fg2),
                ),
                PlayerGlyph(
                  forward ? PlayerGlyphKind.next : PlayerGlyphKind.previous,
                  color: c.fg,
                  size: 26,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final play = Pressable(
      scale: .96,
      semanticLabel: playing ? l10n.pause : l10n.play,
      onTap: () {
        EchoHaptics.lightImpact(context);
        player.toggle();
      },
      child: ColoredBox(
        color: c.fg,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    playing ? 'NOW PLAYING' : 'PAUSED',
                    textScaler: TextScaler.noScaling,
                    style: _mono(c.bg.withValues(alpha: .65)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      badge,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      textScaler: TextScaler.noScaling,
                      style: _mono(c.bg.withValues(alpha: .65), spacing: .8),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Text(
                    playing ? 'PAUSE' : 'PLAY',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 29,
                      height: 1,
                      letterSpacing: .6,
                      color: c.bg,
                    ),
                  ),
                  const Spacer(),
                  PlayPauseGlyph(
                    playing: playing,
                    color: (c.accent ?? c.fg),
                    size: 30,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return Container(
      height: 72,
      decoration: BoxDecoration(border: Border.fromBorderSide(side)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: skip(false)),
          Container(width: _border, color: c.fg),
          Expanded(flex: 3, child: play),
          Container(width: _border, color: c.fg),
          Expanded(child: skip(true)),
        ],
      ),
    );
  }
}

/// 播控条下的工具栏：撕边虚线，五格等宽，每格图标配一行小字。
class PosterToolRow extends StatelessWidget {
  const PosterToolRow({
    super.key,
    required this.casting,
    required this.onCast,
    required this.mode,
    required this.onMode,
    required this.onModes,
    required this.onQueue,
    required this.onPlaylist,
    required this.onLyrics,
    required this.lyricsOpen,
    this.extra,
  });

  final bool casting, lyricsOpen;
  final VoidCallback onCast, onQueue, onModes;
  final VoidCallback? onMode, onPlaylist, onLyrics;
  final PlayMode mode;

  /// 插件入口，有插件时排在最后。
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final modeLabel = switch (mode) {
      PlayMode.sequential => 'ORDER',
      PlayMode.loopAll => 'REPEAT',
      PlayMode.loopOne => 'REPEAT 1',
      PlayMode.shuffle => 'SHUFFLE',
      PlayMode.smartRadio => 'RADIO',
    };
    final cells = <Widget>[
      _Tool(
        kind: casting ? PlayerGlyphKind.casting : PlayerGlyphKind.cast,
        word: 'CAST',
        label: l10n.castToOtherDevices,
        on: casting,
        onTap: onCast,
      ),
      if (onMode case final cycle?)
        _Tool(
          kind: switch (mode) {
            PlayMode.sequential => PlayerGlyphKind.sequential,
            PlayMode.loopAll => PlayerGlyphKind.repeat,
            PlayMode.loopOne => PlayerGlyphKind.repeatOne,
            PlayMode.shuffle => PlayerGlyphKind.shuffle,
            PlayMode.smartRadio => PlayerGlyphKind.smartRadio,
          },
          word: modeLabel,
          label: l10n.playModeSemantics(mode.localizedLabel(l10n)),
          on: mode != PlayMode.sequential,
          onTap: cycle,
          onLongPress: onModes,
        ),
      _Tool(
        kind: PlayerGlyphKind.queue,
        word: 'QUEUE',
        label: l10n.playQueue,
        onTap: onQueue,
      ),
      if (onPlaylist case final add?)
        _Tool(
          kind: PlayerGlyphKind.playlistAdd,
          word: 'SAVE',
          label: l10n.addToPlaylist,
          onTap: add,
        ),
      if (onLyrics case final open?)
        Tooltip(
          message: lyricsOpen ? l10n.retroShowCover : l10n.lyrics,
          child: _Tool(
            kind: lyricsOpen
                ? PlayerGlyphKind.lyricsOn
                : PlayerGlyphKind.lyrics,
            word: lyricsOpen ? 'COVER' : 'LYRIC',
            label: lyricsOpen ? l10n.retroShowCover : l10n.lyrics,
            on: lyricsOpen,
            onTap: open,
          ),
        ),
      ?extra,
    ];
    return CustomPaint(
      painter: _Perforation(c.fg.withValues(alpha: .45)),
      child: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          children: [
            for (var i = 0; i < cells.length; i++) ...[
              if (i > 0)
                Container(
                  width: 1,
                  height: 30,
                  color: c.fg.withValues(alpha: .18),
                ),
              Expanded(child: cells[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({
    required this.kind,
    required this.word,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.on = false,
  });

  final PlayerGlyphKind kind;
  final String word, label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final color = on ? (c.accent ?? c.fg) : c.fg;
    return Pressable(
      scale: .9,
      semanticLabel: label,
      onTap: () {
        EchoHaptics.selectionClick(context);
        onTap();
      },
      onLongPress: onLongPress,
      child: SizedBox(
        height: 52,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            if (on)
              Positioned(
                top: -6,
                child: Transform.rotate(
                  angle: .785,
                  child: Container(
                    width: 7,
                    height: 7,
                    color: (c.accent ?? c.fg),
                  ),
                ),
              ),
            Positioned.fill(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PlayerGlyph(kind, color: color, size: 20),
                  const SizedBox(height: 5),
                  Text(
                    word,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    textScaler: TextScaler.noScaling,
                    style: _mono(
                      on ? (c.accent ?? c.fg) : c.fg2,
                      size: 7.5,
                      spacing: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 票根式的撕边虚线。
class _Perforation extends CustomPainter {
  _Perforation(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    for (var x = 0.0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, 0), Offset(x + 3, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_Perforation old) => old.color != color;
}
