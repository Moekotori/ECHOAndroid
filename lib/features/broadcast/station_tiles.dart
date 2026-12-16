import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'recommended_stations.dart';
import 'station_artwork.dart';

String _playLabel(BuildContext context, String name, StationPlayback state) =>
    context.l10n.playerActionFor(
      state == StationPlayback.playing || state == StationPlayback.buffering
          ? context.l10n.pause
          : context.l10n.play,
      name,
    );

/// 电台名拆成台名和尾部的调频频率，频率放到副标题，标题更干净。
({String name, String? band}) stationTitle(String name) {
  final match = RegExp(
    r'^(.+?)\s*(FM|AM)\s?(\d{2,4}(?:\.\d{1,2})?)\s*$',
    caseSensitive: false,
  ).firstMatch(name.trim());
  if (match == null) return (name: name, band: null);
  return (
    name: match.group(1)!,
    band: '${match.group(2)!.toUpperCase()} ${match.group(3)}',
  );
}

String _subtitle(
  BuildContext context,
  BroadcastStation station,
  StationPlayback state,
) {
  final genre = stationGenre(station);
  final band = stationTitle(station.name).band;
  final parts = switch (state) {
    StationPlayback.failed => [context.l10n.playbackFailedRetry],
    StationPlayback.buffering => [context.l10n.buffering],
    StationPlayback.playing => [context.l10n.onAir, ?band],
    _ => [?band, if (genre.isNotEmpty) genre],
  };
  return parts.isEmpty ? context.l10n.internetRadio : parts.join(' · ');
}

/// 卡片里的一行电台：整行点按收听或暂停，右侧放一个轻量操作。
class StationRow extends StatelessWidget {
  const StationRow({
    super.key,
    required this.station,
    required this.playback,
    required this.onTap,
    this.trailing,
  });

  static const _art = 46.0;

  /// 标题起始的横向位置，分隔线从这里画起。
  static const textStart = 14 + _art + 13;

  final BroadcastStation station;
  final StationPlayback playback;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final live = playback != StationPlayback.idle;
    return PressHighlight(
      onTap: onTap,
      semanticLabel: _playLabel(context, station.name, playback),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            StationArtwork(
              station: station,
              width: _art,
              height: _art,
              playback: playback,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stationTitle(station.name).name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: live ? FontWeight.w600 : FontWeight.w500,
                      color: c.fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _subtitle(context, station, playback),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: live ? c.fg2 : c.fg3,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// 精选横排里的一张电台卡：大封面在上，台名和类型在下。长按打开操作。
class StationCard extends StatelessWidget {
  const StationCard({
    super.key,
    required this.station,
    required this.playback,
    required this.onTap,
    this.onLongPress,
  });

  static const width = 248.0;
  static const artHeight = 152.0;
  static const gap = 12.0;
  static const _lineHeight = 1.3;

  /// 卡片总高：封面加两行字，按系统字号缩放。
  static double heightFor(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return artHeight + 16 + (scale.scale(16) + scale.scale(13)) * _lineHeight;
  }

  final BroadcastStation station;
  final StationPlayback playback;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final genre = stationGenre(station);
    return Pressable(
      scale: .97,
      onTap: onTap,
      onLongPress: onLongPress,
      semanticLabel: _playLabel(context, station.name, playback),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StationArtwork(
              station: station,
              width: width,
              height: artHeight,
              radius: 18,
              playback: playback,
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    stationTitle(station.name).name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: _lineHeight,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.2,
                      color: c.fg,
                    ),
                  ),
                  Text(
                    playback == StationPlayback.idle
                        ? (genre.isEmpty ? context.l10n.internetRadio : genre)
                        : _subtitle(context, station, playback),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: _lineHeight,
                      color: c.fg3,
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

/// 行尾的小图标按钮：不带底色，只有图标。
class StationAction extends StatelessWidget {
  const StationAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Pressable(
    scale: .82,
    onTap: onTap,
    semanticLabel: label,
    child: SizedBox.square(
      dimension: 44,
      child: SwapIcon(
        icon,
        size: 20,
        color: color ?? EchoColors.of(context).fg3,
      ),
    ),
  );
}
