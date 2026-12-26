import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../navidrome/navidrome_actions.dart';
import '../player/player_controller.dart';
import 'device_playlist_actions.dart';
import 'playlist_picker.dart';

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
      final data = await ios.catalog();
      final rows = (data['tracks'] as List? ?? const []).whereType<Map>();
      if (!context.mounted ||
          !rows.any((row) => row['id'] == id && row['available'] != false)) {
        return unavailable();
      }
      final lists = (data['playlists'] as List? ?? const []).whereType<Map>();
      List<String> ids(Map row) => (row['trackIds'] as List).cast<String>();
      final choice = await showEchoSheet<PlaylistDestination>(
        context,
        builder: (_) => PlaylistPicker.paged(
          pending: 1,
          local: true,
          nameLimit: 100,
          page: (query, offset) async => (
            rows: [
              for (final row in lists)
                if ((row['name'] as String).toLowerCase().contains(
                  query.toLowerCase(),
                ))
                  PlaylistTarget(
                    id: row['id'] as String,
                    title: row['name'] as String,
                    count: ids(row).length,
                    contains: ids(row).contains(id) ? 1 : 0,
                    covers: [
                      for (final key in ids(row).take(4))
                        CoverArt(key.hashCode, localTrackId: key),
                    ],
                  ),
            ],
            nextOffset: null,
          ),
        ),
      );
      if (!context.mounted || choice == null) return;
      final target = lists.where((row) => row['id'] == choice.id).firstOrNull;
      if (choice.id != null && target == null) return unavailable();
      final before = target == null ? null : ids(target);
      if ((before?.length ?? 0) >= 10000) {
        showEchoToast(context, l.playlistTooLarge);
        return;
      }
      final saved = await ios.replacePlaylist(
        id: choice.id,
        name: choice.newName,
        expectedName: target?['name'] as String?,
        expectedIds: before,
        trackIds: [...?before, id],
      );
      if (context.mounted) {
        showEchoToast(
          context,
          saved == null ? l.libraryActionFailed : l.playlistAddedCount(1),
        );
      }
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
