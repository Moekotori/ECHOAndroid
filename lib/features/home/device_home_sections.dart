import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import '../library/device_track.dart';
import '../library/device_library_page.dart';
import '../library/track_tile.dart';
import '../player/player_controller.dart';
import '../player/player_selector.dart';
import 'home_section.dart';
import 'section_header.dart';
import 'spring_recent_shelf.dart';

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
  Future<
    ({
      Map<String, List<LocalMusicTrack>> tracks,
      List<LocalCollectionEntry> pinned,
    })
  >?
  _feed;
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  Timer? _refresh;
  bool _visible = false;
  bool _foreground = true;
  bool _dirty = true;

  bool get _active => _visible && _foreground;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = state == AppLifecycleState.resumed;
        if (_active && _dirty) _reload();
      },
    );
    _changes = LocalCollections.homeChanges.listen((_) {
      _dirty = true;
      _refresh?.cancel();
      if (_active) _refresh = Timer(const Duration(milliseconds: 350), _reload);
    }, onError: (Object _) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_visible == visible) return;
    _visible = visible;
    _refresh?.cancel();
    if (_active && _dirty) {
      _dirty = false;
      _feed = _load();
    }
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
    if (!mounted || !_active) return;
    _refresh?.cancel();
    _dirty = false;
    final feed = _load();
    setState(() {
      _feed = feed;
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _refresh?.cancel();
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final player = PlayerScope.read(context);
    final spring = EchoColors.of(context).springChime;

    Widget songs(
      HomeSection section,
      List<LocalMusicTrack> rows, {
      required bool shelf,
    }) {
      final playlist = rows.map(displayDeviceTrack).toList();
      void play(int index) => player.play(
        playlist[index],
        queue: playlist,
        startIndex: index,
        continuation: rows.length < 10
            ? null
            : {'kind': section.name, 'cursor': 1, 'skip': rows.length},
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: section.label(l10n),
            action: l10n.all,
            onAction: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DeviceLibraryPage(
                  library: widget.library,
                  initialKind: LocalCollectionKind.values.byName(section.name),
                ),
              ),
            ),
          ),
          if (shelf && playlist.length > 1)
            SpringRecentShelf(tracks: playlist, onPlay: play)
          else
            for (final (index, track) in playlist.take(5).indexed)
              PlayerSelector<bool?>(
                player: player,
                select: (p) => p.track == track ? p.playing : null,
                builder: (_, playing) => TrackTile(
                  track: track,
                  isCurrent: playing != null,
                  playing: playing == true,
                  onTap: () => play(index),
                ),
              ),
        ],
      );
    }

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
              section: songs(
                section,
                rows,
                shelf:
                    spring &&
                    (section == HomeSection.recent ||
                        section == HomeSection.added &&
                            (feed.tracks[HomeSection.recent.name]?.isEmpty ??
                                true)),
              ),
          if (feed.pinned.isNotEmpty)
            HomeSection.playlists: Column(
              children: [
                SectionHeader(title: l10n.myPlaylists),
                for (final playlist in feed.pinned)
                  ListTile(
                    leading: playlist.coverId == null
                        ? const Icon(Icons.playlist_play)
                        : SizedBox.square(
                            dimension: 44,
                            child: CoverImage(
                              CoverArt(
                                playlist.id.hashCode,
                                localTrackId: playlist.coverId,
                              ),
                              radius: 8,
                            ),
                          ),
                    subtitle: playlist.folder.isEmpty
                        ? null
                        : Text(
                            playlist.folder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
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
