import 'package:echo_platform/echo_platform.dart'
    show LocalAlbumTrackPages, LocalPlaybackQueue, LocalCollections, AppUpdates, LocalCollectionParent;
import 'library_care_page.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/echo_haptics.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../connect/pc_playback_route.dart';
import '../player/player_controller.dart';
import '../tag_editor/album_replay_gain_page.dart';
import '../tag_editor/musicbrainz_tag_page.dart';
import 'device_album_catalog.dart';
import 'device_playlist_actions.dart';
import 'playlist_history.dart';
import 'track.dart';

enum _AlbumAction {
  play,
  shuffle,
  next,
  queue,
  playlist,
  analyzeGain,
  matchTags,
  care,
}

/// 专辑格长按：播放、随机播放、下一首播放、加入队列。选定后才读曲目。
/// 在电脑上播放的来源不提供本机队列操作，与曲目菜单一致。
Future<void> showAlbumActions(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySource source,
  required Album album,
}) async {
  EchoHaptics.selectionClick(context);
  final l10n = context.l10n;
  final onPc = playsOnPc(context, source.kind);
  final action = await showActionSheet<_AlbumAction>(
    context,
    title: album.title,
    rows: [
      (_AlbumAction.play, Icons.play_arrow_rounded, l10n.play),
      (_AlbumAction.shuffle, Icons.shuffle_rounded, l10n.shuffleShort),
      if (!onPc) ...[
        (_AlbumAction.next, Icons.playlist_play_rounded, l10n.playNext),
        (_AlbumAction.queue, Icons.queue_music_rounded, l10n.addToQueue),
      ],
      if (catalog is DeviceAlbumCatalog &&
          source.kind == SourceKind.device) ...[
        (_AlbumAction.playlist, Icons.playlist_add_rounded, l10n.addToPlaylist),
        (_AlbumAction.analyzeGain, Icons.equalizer, l10n.tagAlbumGainAnalyze),
        if (AppUpdates.isAndroid)
          (_AlbumAction.care, Icons.cleaning_services_outlined, l10n.libraryCare),
        (_AlbumAction.matchTags, Icons.manage_search, l10n.tagMusicBrainz),
      ],
    ],
  );
  if (action == null || !context.mounted) return;
  if (action == _AlbumAction.care && catalog is DeviceAlbumCatalog) {
    final id = (await catalog.resolve(album))?.id;
    if (context.mounted && id != null) {
      await openLibraryCare(
        context,
        parent: LocalCollectionParent.album,
        id: id,
        title: album.title,
      );
    }
    return;
  }
  if (catalog is DeviceAlbumCatalog &&
      catalog.library is LocalAlbumTrackPages &&
      (action == _AlbumAction.next ||
          action == _AlbumAction.queue ||
          action == _AlbumAction.playlist)) {
    final player = PlayerScope.read(context);
    final idle = player.track == null || player.isRadio || player.isPodcast;
    final next = action == _AlbumAction.next && !idle;
    try {
      final id = (await catalog.resolve(album))?.id;
      if (!context.mounted) return;
      if (id == null) {
        showEchoToast(context, l10n.libraryActionFailed);
        return;
      }
      if (action == _AlbumAction.playlist) {
        final ids = await const LocalCollections().albumTracks(id);
        if (!context.mounted) return;
        if (ids.isEmpty) {
          showEchoToast(context, l10n.addToPlaylistUnavailable);
        } else {
          await chooseDevicePlaylist(context, ids);
        }
        return;
      }
      await const LocalPlaybackQueue().enqueueAlbum(id, next: next);
      if (context.mounted) {
        showEchoToast(
          context,
          idle
              ? l10n.loadedTrack(album.title)
              : next
              ? l10n.willPlayNext
              : l10n.addedToQueue,
        );
      }
    } on Exception catch (error) {
      if (context.mounted) showEchoToast(context, playlistFailure(l10n, error));
    }
    return;
  }
  final List<Track> tracks;
  try {
    tracks = switch (catalog) {
      final AsyncAlbumCatalog lazy => await lazy.loadAlbumTracks(source, album),
      _ => catalog.albumTracks(source, album),
    };
  } on Exception {
    if (context.mounted) showEchoToast(context, l10n.libraryActionFailed);
    return;
  }
  if (!context.mounted || tracks.isEmpty) return;
  switch (action) {
    case _AlbumAction.care:
      return;
    case _AlbumAction.playlist:
      await chooseDevicePlaylist(context, [
        for (final track in tracks) track.id,
      ]);
    case _AlbumAction.analyzeGain || _AlbumAction.matchTags:
      final library = (catalog as DeviceAlbumCatalog).library;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => action == _AlbumAction.analyzeGain
              ? AlbumReplayGainPage(library: library, tracks: tracks)
              : MusicBrainzTagPage(
                  library: library,
                  album: album,
                  tracks: tracks,
                ),
        ),
      );
    case _AlbumAction.play:
      playFromLibrary(
        context,
        source.kind,
        tracks.first,
        tracks,
        albumQueue: true,
      );
    case _AlbumAction.shuffle:
      final queue = [...tracks]..shuffle();
      playFromLibrary(
        context,
        source.kind,
        queue.first,
        queue,
        albumQueue: true,
        shuffled: true,
      );
    case _AlbumAction.next || _AlbumAction.queue:
      final player = PlayerScope.read(context);
      final idle = player.track == null;
      // 插到当前曲目之后要倒着插，整张专辑才保持原顺序；空闲时按顺序装入。
      final next = action == _AlbumAction.next && !idle;
      for (final t in next ? tracks.reversed : tracks) {
        player.enqueue(t, next: next);
      }
      showEchoToast(
        context,
        idle
            ? l10n.loadedTrack(album.title)
            : next
            ? l10n.willPlayNext
            : l10n.addedToQueue,
      );
  }
}
