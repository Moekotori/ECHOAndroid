import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import 'hold_scrub.dart';
import 'player_controller.dart';
import 'player_glyphs.dart';
import 'poster_controls.dart';
import 'scrapbook_controls.dart';

class LegacyTransport extends StatelessWidget {
  const LegacyTransport({
    super.key,
    required this.look,
    required this.player,
    required this.compact,
    this.split = false,
    required this.modeButton,
    required this.queueButton,
    required this.onScrub,
    this.moreButton,
    this.coverButton,
  });

  final LegacyLyricsLook look;
  final PlayerController player;
  final bool compact;

  /// 横屏分栏：没有「手帐拼贴」的工具栏，播放方式和队列放在按键两侧。
  final bool split;
  final Widget modeButton, queueButton;
  final VoidCallback? onScrub;

  /// 「全屏封面」封面页第二排最右的更多。
  final Widget? moreButton;

  /// 「全屏封面」歌词页一排最右的返回封面。
  final Widget? coverButton;

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    final l10n = context.l10n;
    final playing = player.playing || player.buffering;
    final middle = playing ? PlayerGlyphKind.pause : PlayerGlyphKind.play;
    final middleLabel = playing ? l10n.pause : l10n.play;
    Widget key(
      PlayerGlyphKind kind,
      String label,
      VoidCallback action, {
      double iconSize = 28,
      Color? color,
      Color? fill,
    }) {
      final ink = color ?? colors.fg;
      final face = Center(
        child: PlayerGlyph(kind, size: iconSize, color: ink),
      );
      final content = fill == null
          ? face
          : DecoratedBox(
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              child: face,
            );
      return Pressable(
        semanticLabel: label,
        onTap: () {
          EchoHaptics.selectionClick(context);
          action();
        },
        child: content,
      );
    }

    Widget skip({required bool forward, Color? color, double iconSize = 28}) =>
        HoldScrub(
          player: player,
          forward: forward,
          onSeek: onScrub,
          child: key(
            forward ? PlayerGlyphKind.next : PlayerGlyphKind.previous,
            forward ? l10n.nextTrack : l10n.previousTrack,
            forward ? player.next : player.previous,
            iconSize: iconSize,
            color: color,
          ),
        );

    if (look == LegacyLyricsLook.fullCover) {
      // 照旧版：上一首、播放、下一首挨在中间，下面一排播放方式、队列、更多。
      final side = compact ? 48.0 : 56.0;
      final keys = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: side,
            child: skip(
              forward: false,
              iconSize: compact ? 26 : 30,
              color: colors.fg.withValues(alpha: .92),
            ),
          ),
          SizedBox(width: compact ? 10 : 14),
          SizedBox.square(
            dimension: compact ? 56 : 68,
            child: key(
              middle,
              middleLabel,
              player.toggle,
              iconSize: compact ? 38 : 44,
              color: colors.fg,
            ),
          ),
          SizedBox(width: compact ? 10 : 14),
          SizedBox.square(
            dimension: side,
            child: skip(
              forward: true,
              iconSize: compact ? 26 : 30,
              color: colors.fg.withValues(alpha: .92),
            ),
          ),
        ],
      );
      if (compact) {
        return Row(
          children: [
            queueButton,
            Expanded(child: Center(child: keys)),
            coverButton ?? const SizedBox.square(dimension: 44),
          ],
        );
      }
      return Column(
        children: [
          Padding(padding: const EdgeInsets.only(top: 8), child: keys),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [modeButton, queueButton, ?moreButton],
            ),
          ),
        ],
      );
    }
    if (look == LegacyLyricsLook.typePoster && !compact) {
      final quality = player.track?.quality;
      return PosterTransport(
        player: player,
        badge: quality == null
            ? ''
            : [
                if (quality.mqa) 'MQA' else quality.codec.toUpperCase(),
                if (quality.spec.isNotEmpty && quality.spec != quality.codec)
                  quality.spec,
              ].join(' '),
        onScrub: onScrub,
      );
    }
    if (look == LegacyLyricsLook.scrapbook) {
      return ScrapbookTransport(
        player: player,
        onScrub: onScrub,
        compact: compact,
        leading: split ? modeButton : null,
        trailing: split ? queueButton : null,
      );
    }
    final fullCover = look == LegacyLyricsLook.fullCover;
    final side = compact ? 44.0 : 52.0;
    final main = compact ? 50.0 : 64.0;
    final trackKeys = Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        if (compact) Flexible(child: modeButton),
        SizedBox.square(dimension: side, child: skip(forward: false)),
        SizedBox.square(
          dimension: main,
          child: key(
            middle,
            middleLabel,
            player.toggle,
            iconSize: fullCover ? 42 : 32,
            fill: switch (look) {
              LegacyLyricsLook.grooveSpiral => colors.accent,
              LegacyLyricsLook.fullCover || LegacyLyricsLook.typePoster => null,
              _ => Colors.white,
            },
            color: (fullCover || look == LegacyLyricsLook.typePoster)
                ? colors.fg
                : colors.bg,
          ),
        ),
        SizedBox.square(dimension: side, child: skip(forward: true)),
        if (compact) Flexible(child: queueButton),
      ],
    );
    if (compact) return trackKeys;
    return Column(children: [trackKeys, _tools()]);
  }

  Widget _tools() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [modeButton, queueButton],
  );
}
