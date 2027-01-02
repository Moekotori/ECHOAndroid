import 'package:material_ui/material_ui.dart';

import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import '../player/player_selector.dart';
import '../settings/settings_controller.dart';
import 'track.dart';
import 'track_tile.dart';

/// The iOS library uses the shared track row, with a direct favorite action
/// and repair instead of playback when a local copy is missing.
class IosTrackTile extends StatelessWidget {
  const IosTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.missing = false,
    this.onLongPress,
    this.onFavorite,
  });

  final Track track;
  final VoidCallback? onTap, onLongPress, onFavorite;
  final bool missing;

  @override
  Widget build(BuildContext context) {
    Widget row(bool? playing) => TrackTile(
      track: track,
      isCurrent: playing != null,
      playing: playing == true,
      onTap: onTap,
      onLongPress: onLongPress,
      subtitle: missing ? Text(context.l10n.libraryRepair, maxLines: 1) : null,
      showFavorite: onFavorite == null,
      trailing: onFavorite == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((SettingsScope.maybeOf(
                          context,
                        )?.flag('showTrackDuration') ??
                        true) &&
                    track.duration > Duration.zero &&
                    MediaQuery.sizeOf(context).width >= 375)
                  Text(
                    formatDuration(track.duration),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                IconButton(
                  tooltip: context.l10n.libraryFavorites,
                  icon: SwapIcon(
                    track.favorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                  ),
                  isSelected: track.favorite,
                  onPressed: onFavorite,
                ),
              ],
            ),
    );
    final player = context
        .getInheritedWidgetOfExactType<PlayerScope>()
        ?.notifier;
    if (player == null) return row(null);
    return PlayerSelector<bool?>(
      player: player,
      select: (p) => p.track == track ? p.playing : null,
      builder: (_, playing) => row(playing),
    );
  }
}
