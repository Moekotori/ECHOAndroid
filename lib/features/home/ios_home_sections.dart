import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../l10n/localization.dart';
import '../library/ios_collection_page.dart';
import '../library/ios_import_actions.dart';
import '../library/ios_library_model.dart';
import '../library/ios_track_tile.dart';
import '../library/track.dart';
import 'home_greeting.dart';
import 'home_section.dart';
import 'section_header.dart';
import 'spring_recent_shelf.dart';

class IosHomeSections extends StatelessWidget {
  const IosHomeSections({
    super.key,
    required this.library,
    required this.compose,
    required this.openLibrary,
  });

  final IosLibraryModel library;
  final Widget Function(Map<HomeSection, Widget>, Widget?) compose;
  final VoidCallback openLibrary;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final index = library.index;
    final recent = index.available(library.recent);
    final spring = EchoColors.of(context).springChime;

    Widget songs(
      HomeSection section,
      List<Track> tracks,
      IosCollection collection, {
      bool shelf = false,
    }) {
      void play(int i) => playIosQueue(context, tracks, i);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: section.label(l),
            action: l.all,
            onAction: () => openIosCollection(context, library, collection),
          ),
          if (shelf && spring && tracks.length > 1)
            SpringRecentShelf(tracks: tracks.take(10).toList(), onPlay: play)
          else
            for (final (i, track) in tracks.take(5).indexed)
              IosTrackTile(track: track, onTap: () => play(i)),
        ],
      );
    }

    final empty = library.failed || index.playable.isEmpty;
    return compose(
      {
        HomeSection.greeting: const HomeGreeting(),
        if (recent.isNotEmpty)
          HomeSection.recent: songs(
            HomeSection.recent,
            recent,
            IosCollection.recent,
            shelf: true,
          ),
        if (index.added.isNotEmpty)
          HomeSection.added: songs(
            HomeSection.added,
            index.added,
            IosCollection.added,
            shelf: recent.isEmpty,
          ),
        if (library.playlists.isNotEmpty || index.favorites.isNotEmpty)
          HomeSection.playlists: Column(
            children: [
              SectionHeader(title: l.myPlaylists),
              if (index.favorites.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.favorite_rounded),
                  title: Text(l.libraryFavorites),
                  subtitle: Text(l.trackCount(index.favorites.length)),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openIosCollection(
                    context,
                    library,
                    IosCollection.favorites,
                  ),
                ),
              for (final list in library.playlists.take(4))
                IosPlaylistTile(library: library, playlist: list),
            ],
          ),
      },
      !empty
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 32),
              child: !library.loaded && !library.failed
                  ? const LinearProgressIndicator()
                  : Column(
                      children: [
                        const Icon(Icons.library_music_outlined, size: 52),
                        const SizedBox(height: 20),
                        Text(
                          library.failed
                              ? l.localLibraryLoadFailed
                              : l.iosFilesDetail,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        IosImportActions(library: library),
                        if (index.unavailable.isNotEmpty || library.failed)
                          TextButton(
                            onPressed: openLibrary,
                            child: Text(l.openLocalLibrary),
                          ),
                      ],
                    ),
            ),
    );
  }
}
