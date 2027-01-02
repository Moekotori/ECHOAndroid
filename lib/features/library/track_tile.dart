import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_tint.dart';
import '../../design/eq_bars.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import 'format_badge.dart';
import 'track.dart';
import 'track_details.dart';
import '../settings/settings_controller.dart';
import '../../l10n/localization.dart';

/// 曲目行：封面 56（小圆角）、标题、规格与艺人专辑、时长。正在播放的行标题染封面色，封面上叠跳动竖条。
///
/// 长按默认等同点「更多」；传 [onLongPress] 可改成别的操作（如进入多选）。
class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.isCurrent,
    required this.playing,
    required this.onTap,
    this.subtitle,
    this.trailing,
    this.onMore,
    this.onLongPress,
    this.showFavorite = true,
    this.rightPadding = 8,
  });

  static const extent = 72.0;

  final Track track;
  final bool isCurrent, playing;
  final bool showFavorite;
  final VoidCallback? onTap;
  final Widget? subtitle, trailing;
  final VoidCallback? onMore, onLongPress;
  final double rightPadding;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final titleColor = isCurrent ? c.tintInk(CoverTint.of(context)) : c.fg;
    // 平板横屏的宽列表按桌面端分栏：标题、艺人、专辑、规格各占一列。
    if (useTabletLandscape(context) && subtitle == null && trailing == null) {
      return LayoutBuilder(
        builder: (context, box) =>
            _row(context, c, titleColor, columns: box.maxWidth >= 820),
      );
    }
    return _row(context, c, titleColor, columns: false);
  }

  Widget _row(
    BuildContext context,
    EchoColors c,
    Color titleColor, {
    required bool columns,
  }) {
    return Pressable(
      scale: .985,
      onTap: onTap,
      onLongPress: onLongPress ?? onMore,
      semanticLabel: context.l10n.playTrackSemantics(track.title, track.artist),
      child: SizedBox(
        height: extent,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, rightPadding, 0),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 56,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CoverImage(track.cover, radius: 6),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.medium),
                      switchInCurve: Motion.emphasized,
                      child: isCurrent
                          ? DecoratedBox(
                              key: const ValueKey('eq'),
                              decoration: BoxDecoration(
                                color: const Color(0x6B000000),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Center(child: EqBars(playing: playing)),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (isCurrent && c.springChime)
                      const Positioned(
                        right: 0,
                        bottom: 0,
                        child: SpringArt('star', width: 15),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              if (columns)
                ..._columns(context, titleColor)
              else
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedDefaultTextStyle(
                        duration: Motion.of(context, Motion.medium),
                        style: TextStyle(
                          fontFamily: DefaultTextStyle.of(
                            context,
                          ).style.fontFamily,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                          color: titleColor,
                        ),
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: 4),
                      subtitle ??
                          _Meta(track: track, showFavorite: showFavorite),
                    ],
                  ),
                ),
              trailing ??
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (SettingsScope.maybeOf(
                            context,
                          )?.flag('showTrackDuration') ??
                          true) ...[
                        const SizedBox(width: 8),
                        Text(
                          formatDuration(track.duration),
                          style: TextStyle(
                            fontSize: 12,
                            color: c.fg3,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      if (onMore != null)
                        EchoIconButton(
                          icon: Icons.more_vert_rounded,
                          label: context.l10n.moreActions,
                          onTap: onMore,
                          size: 34,
                          iconSize: 19,
                          color: c.fg3,
                        )
                      else
                        const SizedBox(width: 8),
                    ],
                  ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _columns(BuildContext context, Color titleColor) {
    final c = EchoColors.of(context);
    final cell = TextStyle(fontSize: 14, color: c.fg2);
    Widget text(String value, TextStyle style) =>
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return [
      Expanded(
        flex: 5,
        child: Row(
          children: [
            Flexible(
              child: AnimatedDefaultTextStyle(
                duration: Motion.of(context, Motion.medium),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: titleColor,
                ),
                child: text(track.title, const TextStyle()),
              ),
            ),
            if (showFavorite && track.favorite) ...[
              const SizedBox(width: 8),
              Icon(
                Icons.favorite_rounded,
                size: 13,
                color: c.decor?.like ?? c.fg2,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(width: 20),
      Expanded(flex: 3, child: text(track.artist, cell)),
      const SizedBox(width: 20),
      Expanded(flex: 3, child: text(track.album, cell)),
      if (SettingsScope.maybeOf(context)?.flag('formatTags') ?? true) ...[
        const SizedBox(width: 16),
        SizedBox(
          width: 84,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FormatBadge(track.quality),
          ),
        ),
      ],
    ];
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.track, required this.showFavorite});
  final Track track;
  final bool showFavorite;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final options = SettingsScope.maybeOf(context);
    final fields = [
      if (options?.flag('showTrackSize') == true && (track.sizeBytes ?? 0) > 0)
        formatTrackSize(context.l10n, track.sizeBytes!),
      if (options?.flag('showTrackFolder') == true && track.folder.isNotEmpty)
        track.folder,
      if (track.artist.isNotEmpty) track.artist,
      if (track.album.isNotEmpty) track.album,
    ];
    return Row(
      children: [
        if ((options?.flag('formatTags') ?? true) &&
            track.quality.badge.isNotEmpty) ...[
          FormatBadge(track.quality),
          const SizedBox(width: 6),
        ],
        if (showFavorite && track.favorite) ...[
          Icon(Icons.favorite_rounded, size: 12, color: c.decor?.like ?? c.fg2),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            fields.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: c.fg2),
          ),
        ),
      ],
    );
  }
}
