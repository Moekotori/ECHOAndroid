import 'package:echo_platform/echo_platform.dart'
    show LocalAlbumTrackPages, LocalPlaybackQueue;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../connect/pc_playback_route.dart';
import '../player/player_controller.dart';
import '../tag_editor/album_replay_gain_page.dart';
import '../tag_editor/musicbrainz_tag_page.dart';
import 'device_album_catalog.dart';
import 'track.dart';

enum _AlbumAction { play, shuffle, next, queue, analyzeGain, matchTags }

/// 专辑格长按：播放、随机播放、下一首播放、加入队列。选定后才读曲目。
/// 在电脑上播放的来源不提供本机队列操作，与曲目菜单一致。
Future<void> showAlbumActions(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySource source,
  required Album album,
}) async {
  HapticFeedback.selectionClick();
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
        (_AlbumAction.analyzeGain, Icons.equalizer, l10n.tagAlbumGainAnalyze),
        (_AlbumAction.matchTags, Icons.manage_search, l10n.tagMusicBrainz),
      ],
    ],
  );
  if (action == null || !context.mounted) return;
  if (catalog is DeviceAlbumCatalog &&
      catalog.library is LocalAlbumTrackPages &&
      (action == _AlbumAction.next || action == _AlbumAction.queue)) {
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
    } on Exception {
      if (context.mounted) showEchoToast(context, l10n.libraryActionFailed);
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
