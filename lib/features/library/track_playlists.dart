import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_library_page.dart';
import 'track.dart';

/// Resolve membership only on demand. An ordinary list can contain the same
/// song multiple times and should still appear just once here.
Future<void> showTrackPlaylists(
  BuildContext context,
  LocalMusicLibrary library,
  Track track,
) async {
  final l = context.l10n;
  try {
    final entries = await const LocalCollections().containing(track.id);
    if (!context.mounted) return;
    if (entries.isEmpty) {
      showEchoToast(context, l.playlistMembershipEmpty);
      return;
    }
    final entry = await showActionSheet<LocalCollectionEntry>(
      context,
      title: l.playlistMembership,
      note: track.title,
      rows: [
        for (final row in entries)
          (
            row,
            row.id == 'local:liked'
                ? Icons.favorite_rounded
                : row.id.startsWith('local:rule:')
                ? Icons.auto_awesome_rounded
                : row.id.startsWith('files:')
                ? Icons.description_outlined
                : Icons.queue_music_rounded,
            row.id == 'local:liked'
                ? l.likedPlaylist
                : [
                    if (row.folder.isNotEmpty) row.folder,
                    row.title,
                  ].join(' / '),
          ),
      ],
    );
    if (!context.mounted || entry == null) return;
    if (entry.id == 'local:liked') {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => DeviceLibraryPage(
            library: library,
            initialKind: LocalCollectionKind.liked,
          ),
        ),
      );
    } else {
      final route = restoreDeviceLibraryRoute(
        library,
        deviceCollectionSettings(LocalCollectionParent.playlist, entry),
      );
      if (route != null) await Navigator.push(context, route);
    }
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}
