import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/eq_bars.dart';
import '../../design/pressable.dart';
import '../../design/snap_physics.dart';
import '../../design/spring_chime/jacket.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import '../player/player_controller.dart';
import '../player/player_selector.dart';
import '../settings/settings_controller.dart';

/// 只改变本机首页的展示方式，队列和续页仍由 DeviceHomeSections 提供。
class SpringRecentShelf extends StatelessWidget {
  const SpringRecentShelf({
    super.key,
    required this.tracks,
    required this.onPlay,
  });
  final List<Track> tracks;
  final ValueChanged<int> onPlay;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.read(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final maxSide = useTabletLandscape(context)
            ? (MediaQuery.sizeOf(context).height * .18).clamp(116.0, 168.0)
            : 168.0;
        final side =
            ((box.maxWidth - 32 - gap) / (tracks.length == 2 ? 2 : 2.62)).clamp(
              108.0,
              maxSide,
            );
        return SizedBox(
          height:
              side +
              22 +
              (scaler.scale(14) * 1.3).ceil() +
              (scaler.scale(12) * 1.3).ceil(),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 9, 16, 0),
            physics: SnapScrollPhysics(extent: side + gap),
            itemCount: tracks.length,
            separatorBuilder: (_, _) => const SizedBox(width: gap),
            itemBuilder: (context, i) {
              final track = tracks[i];
              return SizedBox(
                width: side,
                child: PlayerSelector<bool?>(
                  player: player,
                  select: (p) => p.track == track ? p.playing : null,
                  builder: (context, playing) => _SongCard(
                    track: track,
                    playing: playing,
                    onTap: () => onPlay(i),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _SongCard extends StatelessWidget {
  const _SongCard({
    required this.track,
    required this.playing,
    required this.onTap,
  });
  final Track track;
  final bool? playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final duration =
        SettingsScope.maybeOf(context)?.flag('showTrackDuration') ?? true;
    return Pressable(
      onTap: onTap,
      semanticLabel: context.l10n.playTrackSemantics(track.title, track.artist),
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: SpringJacket(
              frame: playing == null ? SpringFrame.detail : SpringFrame.current,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverImage(track.cover, radius: 6, border: false),
                  if (duration || playing != null)
                    PositionedDirectional(
                      end: 7,
                      bottom: 7,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: playing == null
                              ? const Color(0x990f0719)
                              : const Color(0xe0b82349),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (playing != null) ...[
                                EqBars(
                                  playing: playing!,
                                  size: const Size(11, 11),
                                ),
                                if (duration) const SizedBox(width: 4),
                              ],
                              if (duration)
                                Text(
                                  formatDuration(track.duration),
                                  textScaler: MediaQuery.textScalerOf(
                                    context,
                                  ).clamp(maxScaleFactor: 1.4),
                                  style: const TextStyle(
                                    color: Color(0xffffffff),
                                    fontSize: 11,
                                    height: 1.15,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: playing != null ? c.accent : c.fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, height: 1.3, color: c.fg2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
