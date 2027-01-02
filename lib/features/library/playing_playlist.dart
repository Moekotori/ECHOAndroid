import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../navidrome/navidrome_actions.dart';
import '../player/player_controller.dart';
import 'device_playlist_actions.dart';
import 'ios_playlist_picker.dart';

/// Keep the song and account fixed while the destination sheet is open.
Future<void> addPlayingTrack(
  BuildContext context,
  String id, {
  IosAudioFiles? ios,
}) async {
  final l = context.l10n;
  final player = PlayerScope.read(context);
  final state = player.nativeState;
  final song = state.trackId == id ? state.navidromeSong : null;
  void unavailable() {
    if (context.mounted) showEchoToast(context, l.addToPlaylistUnavailable);
  }

  try {
    if (song != null) {
      final cloud = CloudLibrary.device;
      final library = NavidromeLibrary.device;
      if (cloud == null || library == null) return unavailable();
      Future<CloudSource?> account() async => (await cloud.sources()).entries
          .where(
            (s) =>
                s.provider == CloudProvider.navidrome && s.id == song.sourceId,
          )
          .firstOrNull;
      final source = await account();
      if (!context.mounted || source == null) return unavailable();
      final choice = await pickNavidromePlaylist(context, library, source);
      if (!context.mounted || choice == null) return;
      final current = await account();
      if (!context.mounted ||
          current == null ||
          current.endpoint != source.endpoint ||
          current.username != source.username) {
        return unavailable();
      }
      await library.change(
        source.id,
        choice.newName == null
            ? NavidromeChange.addSong
            : NavidromeChange.createPlaylist,
        key: choice.id,
        name: choice.newName,
        song: song.key,
      );
      if (context.mounted) showEchoToast(context, l.navidromeSavedOnServer);
      return;
    }
    if (ios != null) {
      await chooseIosPlaylist(context, ios, [id]);
      return;
    }
    if (id.startsWith('file:') ||
        id.startsWith('cloud:') ||
        id.startsWith('incoming:') ||
        PluginSourceMedia.isPluginTrack(id) ||
        state.trackId == id && state.linkTrackId != null) {
      return unavailable();
    }
    final eligible = await const LocalCollections().playlistQueueTracks([id]);
    if (!context.mounted || !eligible.contains(id)) return unavailable();
    await chooseDevicePlaylist(context, [id]);
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(
        context,
        song == null ? l.libraryActionFailed : cloudError(context, error),
      );
    }
  }
}
