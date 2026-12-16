import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../library/device_track.dart';
import '../library/device_library_page.dart';
import '../library/track_tile.dart';
import '../player/player_controller.dart';
import 'home_section.dart';
import 'section_header.dart';

class DeviceHomeSections extends StatefulWidget {
  const DeviceHomeSections({
    super.key,
    required this.library,
    required this.openLibrary,
    required this.compose,
  });
  final LocalMusicLibrary library;
  final VoidCallback openLibrary;
  final Widget Function(Map<HomeSection, Widget> sections, Widget? status)
  compose;

  @override
  State<DeviceHomeSections> createState() => _DeviceHomeSectionsState();
}

class _DeviceHomeSectionsState extends State<DeviceHomeSections> {
  static const _collections = LocalCollections();
  late Future<
    ({
      Map<String, List<LocalMusicTrack>> tracks,
      List<LocalCollectionEntry> pinned,
    })
  >
  _feed;
  late final StreamSubscription<void> _changes;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _feed = _load();
    _changes = LocalCollections.homeChanges.listen((_) {
      _refresh?.cancel();
      _refresh = Timer(const Duration(milliseconds: 350), _reload);
    }, onError: (Object _) {});
  }

  Future<
    ({
      Map<String, List<LocalMusicTrack>> tracks,
      List<LocalCollectionEntry> pinned,
    })
  >
  _load() async {
    final tracks = _collections.homeFeed();
    final pinned = _collections.pinnedPlaylists().onError<Exception>(
      (_, _) => [],
    );
    return (tracks: await tracks, pinned: await pinned);
  }

  void _reload() {
    if (!mounted) return;
    final feed = _load();
    setState(() {
      _feed = feed;
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final player = PlayerScope.of(context);
    return FutureBuilder(
      future: _feed,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return widget.compose(
            {},
            TextButton(onPressed: _reload, child: Text(l10n.retry)),
          );
        }
        final feed = snapshot.data;
        if (feed == null) {
          return widget.compose({}, const LinearProgressIndicator());
        }
        final sections = <HomeSection, Widget>{
          for (final section in HomeSection.device.skip(1))
            if (feed.tracks[section.name] case final rows? when rows.isNotEmpty)
              section: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeader(
                    title: section.label(l10n),
                    action: l10n.all,
                    onAction: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DeviceLibraryPage(
                          library: widget.library,
                          initialKind: LocalCollectionKind.values.byName(
                            section.name,
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final (index, track)
                      in rows.take(5).map(displayDeviceTrack).indexed)
                    TrackTile(
                      track: track,
                      isCurrent: player.track == track,
                      playing: player.playing,
                      onTap: () => player.play(
                        track,
                        queue: rows.map(displayDeviceTrack).toList(),
                        startIndex: index,
                      ),
                    ),
                ],
              ),
          if (feed.pinned.isNotEmpty)
            HomeSection.playlists: Column(
              children: [
                SectionHeader(title: l10n.myPlaylists),
                for (final playlist in feed.pinned)
                  ListTile(
                    leading: const Icon(Icons.playlist_play),
                    title: Text(playlist.title),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DeviceLibraryPage(
                          library: widget.library,
                          parent: LocalCollectionParent.playlist,
                          entry: playlist,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
        };
        return widget.compose(
          sections,
          sections.isEmpty
              ? Center(
                  child: TextButton(
                    onPressed: widget.openLibrary,
                    child: Text(l10n.openLocalLibrary),
                  ),
                )
              : null,
        );
      },
    );
  }
}
