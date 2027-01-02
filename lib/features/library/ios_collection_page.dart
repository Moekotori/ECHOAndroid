import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/empty_state.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'ios_library_model.dart';
import 'ios_track_tile.dart';
import 'track.dart';

/// Resolve IDs again when the catalog changes. A repeated song keeps its
/// actual index even after a missing member is filtered out.
enum IosCollection { added, recent, favorites, playlist }

void openIosCollection(
  BuildContext context,
  IosLibraryModel library,
  IosCollection collection, {
  String? playlistId,
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => ListenableBuilder(
        listenable: library,
        builder: (context, _) {
          final l = context.l10n;
          final index = library.index;
          final playlist = library.playlists
              .where((p) => p['id'] == playlistId)
              .firstOrNull;
          final (title, tracks) = switch (collection) {
            IosCollection.added => (l.recentlyAdded, index.added),
            IosCollection.recent => (
              l.libraryRecentPlayback,
              index.available(library.recent),
            ),
            IosCollection.favorites => (
              l.libraryFavorites,
              index.available(index.favorites),
            ),
            IosCollection.playlist => (
              playlist?['name'] as String? ?? l.playlists,
              index.available(index.resolve(playlist?['trackIds'])),
            ),
          };
          return Scaffold(
            appBar: AppBar(title: Text(title)),
            body: SafeArea(
              top: false,
              child: CustomScrollView(
                slivers: [
                  if (tracks.isEmpty)
                    EchoEmptyState(
                      icon: Icons.music_note_outlined,
                      title: l.iosNoAudioFiles,
                    ).sliver()
                  else
                    SliverList.builder(
                      itemCount: tracks.length,
                      itemBuilder: (context, i) {
                        final track = tracks[i];
                        return IosTrackTile(
                          track: track,
                          onTap: () => playIosQueue(context, tracks, i),
                          onFavorite: () async {
                            try {
                              await library.files.favorite(
                                track.id,
                                !track.favorite,
                              );
                            } on Exception {
                              if (context.mounted) {
                                showEchoToast(context, l.libraryActionFailed);
                              }
                            }
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

void playIosQueue(BuildContext context, List<Track> tracks, int i) {
  PlayerScope.read(context).play(tracks[i], queue: tracks, startIndex: i);
}

class IosPlaylistTile extends StatelessWidget {
  const IosPlaylistTile({
    super.key,
    required this.library,
    required this.playlist,
  });

  final IosLibraryModel library;
  final Map playlist;

  @override
  Widget build(BuildContext context) {
    final ids = playlist['trackIds'] as List? ?? const [];
    final first = ids
        .map((id) => library.index.byId[id])
        .whereType<Track>()
        .firstOrNull;
    return ListTile(
      leading: first == null
          ? const Icon(Icons.playlist_play_rounded)
          : SizedBox.square(
              dimension: 44,
              child: CoverImage(first.cover, radius: 6),
            ),
      title: Text(
        playlist['name'] as String,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(context.l10n.trackCount(ids.length)),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => openIosCollection(
        context,
        library,
        IosCollection.playlist,
        playlistId: playlist['id'] as String,
      ),
    );
  }
}
