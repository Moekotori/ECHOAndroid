import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';

import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import '../../app/tab_reselect.dart';

import '../../design/cover_art.dart';
import '../../design/morph_tabs.dart';
import '../../design/search_field.dart';
import '../bands/artist_bands.dart';
import '../bands/band_browser.dart';
import '../bands/band_directory.dart';
import '../bands/band_library.dart';
import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'track.dart';
import 'ios_playlist.dart';
import 'device_playlist_order_page.dart';
import 'playlist_action_sheet.dart';
import 'playlist_name_sheet.dart';
import '../../design/echo_dialog.dart';

class IosLibrarySources extends StatefulWidget {
  const IosLibrarySources({
    super.key,
    required this.service,
    required this.computer,
    this.onLyricsChanged,
  });

  final IosAudioFiles? service;
  final Widget computer;
  final ValueChanged<String>? onLyricsChanged;

  @override
  State<IosLibrarySources> createState() => _IosLibrarySourcesState();
}

class _IosLibrarySourcesState extends State<IosLibrarySources> {
  late final _supported = widget.service?.supported();
  late final _memory = PageMemory.maybeOf(context);
  late int _selected = _memory?.index('ios-library/source', 2) ?? 0;
  late bool _visitedComputer = _selected == 1;

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    if (service == null) return widget.computer;
    return FutureBuilder(
      future: _supported,
      builder: (context, snapshot) {
        if (snapshot.data != true) return widget.computer;
        final l = context.l10n;
        return Column(
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: MorphTabs(
                  labels: [l.iosLocalFiles, l.computer],
                  index: _selected,
                  onChanged: (value) => setState(() {
                    _selected = value;
                    if (value == 1) _visitedComputer = true;
                    _memory?.write('ios-library/source', value);
                  }),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _selected,
                sizing: StackFit.expand,
                children: [
                  TabReselectBoundary(
                    active: _selected == 0,
                    child: _LocalFiles(
                      service: service,
                      onLyricsChanged: widget.onLyricsChanged,
                    ),
                  ),
                  if (_visitedComputer)
                    TabReselectBoundary(
                      active: _selected == 1,
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: widget.computer,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LocalFiles extends StatefulWidget {
  const _LocalFiles({required this.service, this.onLyricsChanged});
  final IosAudioFiles service;
  final ValueChanged<String>? onLyricsChanged;

  @override
  State<_LocalFiles> createState() => _LocalFilesState();
}

({List<String> ids, int total}) _matchPlaylistInBackground(
  (String, List<Map>) input,
) => matchIosPlaylist(input.$1, input.$2);

enum _View { songs, albums, artists, bands, favorites, playlists, recent }

class _LocalFilesState extends State<_LocalFiles> {
  final _bandSearch = TextEditingController();
  List<String> _bandNames = const [];
  late final _states = widget.service.states;
  _IosTrackIndex? _trackIndex;

  _IosTrackIndex _indexFor(Map<Object?, Object?>? data) {
    final rows = data?['tracks'] as List? ?? const [];
    final favorites = data?['favorites'] as List? ?? const [];
    final cached = _trackIndex;
    if (cached != null &&
        identical(cached.rows, rows) &&
        identical(cached.favoriteIds, favorites)) {
      return cached;
    }
    return _trackIndex = _IosTrackIndex(rows, favorites);
  }

  bool _importing = false;
  late final _memory = PageMemory.maybeOf(context);
  late _View _view =
      _memory?.choice('ios-library/view', _View.values) ?? _View.songs;
  late String? _group = _memory?.read<String>(
    'ios-library/group/${_view.name}',
  );
  final _position = RememberedScroll();

  void _selectGroup(String? group) => setState(() {
    _group = group;
    if (_view != _View.bands) {
      _memory?.write('ios-library/group/${_view.name}', group);
    }
  });

  @override
  void dispose() {
    _bandSearch.dispose();
    _position.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.iosAudioFilesError);
    }
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await _run(() async {
        await widget.service.importFiles();
      });
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _relink(Track track) async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await _run(() async {
        await widget.service.relinkFile(track.id);
      });
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _importLyrics(Track track, bool isCue) async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      var whole = false;
      if (isCue) {
        final l = context.l10n;
        final choice = await showEchoDialog<bool>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(l.lyricsCueTimeline),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l.lyricsCueTrack),
              ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l.lyricsCueDisc),
              ),
            ],
          ),
        );
        if (choice == null || !mounted) return;
        whole = choice;
      }
      final imported = await widget.service.importLyrics(
        track.id,
        whole: whole,
      );
      if (imported && mounted) widget.onLyricsChanged?.call(track.id);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _play(Track track, List<Track> queue, {int? index}) {
    final player = context
        .getInheritedWidgetOfExactType<PlayerScope>()
        ?.notifier;
    if (player?.isNative == true) {
      player!.play(
        track,
        queue: queue,
        startIndex: index ?? queue.indexOf(track),
      );
    } else {
      _run(() => widget.service.play(track.id));
    }
  }

  void _playVisible(List<Track> tracks, int selected, Set<String> unavailable) {
    if (unavailable.isEmpty) {
      _play(tracks[selected], tracks, index: selected);
      return;
    }
    final queue = <Track>[];
    var start = 0;
    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      if (unavailable.contains(track.id)) continue;
      if (i == selected) start = queue.length;
      queue.add(track);
    }
    _play(tracks[selected], queue, index: start);
  }

  Future<void> _newPlaylist({Track? first}) async {
    final l = context.l10n;
    var name = '';
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.iosNewPlaylist),
        content: TextField(
          maxLength: 100,
          autofocus: true,
          onChanged: (value) => name = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || name.trim().isEmpty) return;
    await _run(() async {
      if (first == null) {
        await widget.service.createPlaylist(name.trim());
      } else {
        await widget.service.replacePlaylist(
          name: name.trim(),
          trackIds: [first.id],
        );
      }
    });
  }

  Future<void> _showTrackActions(
    Track track,
    List<Map> playlists, {
    String? currentPlaylist,
    int? position,
    required bool isCue,
    required bool hasSelectedLyrics,
  }) async {
    final l = context.l10n;
    final id = await showEchoDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(track.title),
        children: [
          for (final list in playlists)
            if (list['id'] != currentPlaylist)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, list['id']),
                child: Text(list['name'] as String),
              ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(l.iosNewPlaylist),
          ),
          if (!_importing)
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context);
                _importLyrics(track, isCue);
              },
              child: Text(l.tagLyricsImport),
            ),
          if (hasSelectedLyrics && !_importing)
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(context);
                _run(() async {
                  await widget.service.clearLyricsSelection(track.id);
                  if (mounted) widget.onLyricsChanged?.call(track.id);
                });
              },
              child: Text(l.restoreAutomaticLyrics),
            ),
          if (currentPlaylist != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, currentPlaylist),
              child: Text(l.libraryRemoveFromPlaylist),
            ),
        ],
      ),
    );
    if (!mounted || id == null) return;
    if (id.isEmpty) {
      await _newPlaylist(first: track);
    } else {
      await _run(
        () => widget.service.editPlaylist(
          id,
          track.id,
          add: id != currentPlaylist,
          position: position,
        ),
      );
    }
  }

  Future<void> _importPlaylist(List<Map> rows) => _run(() async {
    final picked = await widget.service.pickPlaylist();
    if (picked == null || !mounted) return;
    final text = picked['text']!;
    final result = text.length > 256 * 1024
        ? await compute(_matchPlaylistInBackground, (text, rows))
        : matchIosPlaylist(text, rows);
    if (!mounted) return;
    final l = context.l10n;
    final name = picked['name']!;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(name),
        content: Text(
          '${l.trackCount(result.ids.length)} · ${l.playlistM3uImportCounts(result.total - result.ids.length, result.ids.length - result.ids.toSet().length)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: result.ids.isEmpty
                ? null
                : () => Navigator.pop(dialog, true),
            child: Text(l.save),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final id = await widget.service.replacePlaylist(
      name: name,
      trackIds: result.ids,
    );
    if (mounted && id != null) _selectGroup(id);
  });

  Future<void> _managePlaylist(
    String action,
    Map playlist,
    List<Track> tracks,
  ) async {
    final id = playlist['id'] as String;
    final title = playlist['name'] as String;
    final ids = (playlist['trackIds'] as List).cast<String>();
    switch (action) {
      case 'order':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlaylistOrderPage(
              source: IosPlaylistOrder(widget.service, id, tracks),
            ),
          ),
        );
      case 'rename':
        final name = await askPlaylistName(context, current: title);
        if (!mounted || name == null) return;
        await _run(() async {
          await widget.service.replacePlaylist(
            id: id,
            name: name,
            trackIds: ids,
            expectedIds: ids,
            expectedName: title,
          );
        });
      case 'delete':
        if (!await confirmPlaylistDelete(context, name: title) || !mounted) {
          return;
        }
        await _run(() async {
          if (await widget.service.deletePlaylist(
                id,
                expectedIds: ids,
                expectedName: title,
              ) &&
              mounted) {
            _selectGroup(null);
          }
        });
      case 'export':
        await _run(() async {
          await widget.service.exportPlaylist(id);
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return StreamBuilder(
      stream: _states,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final index = _indexFor(data);
        final lists = (data?['playlists'] as List? ?? const []).cast<Map>();
        final labels = {
          _View.songs: l.tracks,
          _View.albums: l.albums,
          _View.artists: l.libraryArtists,
          _View.bands: l.libraryBands,
          _View.favorites: l.libraryFavorites,
          _View.playlists: l.playlists,
          _View.recent: l.historyRecent,
        };
        final group = _group;
        final groups = switch (_view) {
          _View.albums => index.albums,
          _View.artists => index.artists,
          _ => null,
        };
        final groupKeys = switch (_view) {
          _View.albums => index.albumKeys,
          _View.artists => index.artistKeys,
          _ => null,
        };
        final groupedTracks = groups?[group];
        final playlist = _view == _View.playlists
            ? lists.where((list) => list['id'] == group).firstOrNull
            : null;
        final isGrouping = groups != null || _view == _View.playlists;
        String groupTitle(Track track) => switch (_view) {
          _View.albums => track.album.isEmpty ? l.iosUnknownAlbum : track.album,
          _ => track.artist.isEmpty ? l.iosUnknownArtist : track.artist,
        };
        final selected = _view == _View.bands
            ? group
            : groupedTracks == null
            ? (playlist?['name'] as String?)
            : groupTitle(groupedTracks.last);
        final visible = switch (_view) {
          _View.songs => index.tracks,
          _View.bands =>
            group == null ? const <Track>[] : index.bandTracks(_bandNames),
          _View.favorites => index.favorites,
          _View.recent => index.resolve(data?['recent']),
          _View.artists || _View.albums => groupedTracks ?? const <Track>[],
          _View.playlists => index.resolve(playlist?['trackIds']),
        };
        _position.restore(
          context,
          'ios-library/${_view.name}/${selected == null ? '' : Uri.encodeComponent(group!)}',
          ready: data != null,
        );
        return Material(
          type: MaterialType.transparency,
          child: CustomScrollView(
            controller: _position.controller,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _importing ? null : _import,
                        icon: const Icon(Icons.file_open_outlined),
                        label: Text(l.iosImportAudio),
                      ),
                      DropdownButton<_View>(
                        isExpanded: true,
                        value: _view,
                        items: [
                          for (final entry in labels.entries)
                            DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            _view = value;
                            _group = _memory?.read<String>(
                              'ios-library/group/${value.name}',
                            );
                            _memory?.write('ios-library/view', value.name);
                          });
                        },
                      ),
                      if (_view == _View.playlists && selected == null)
                        TextButton.icon(
                          onPressed: () => _newPlaylist(),
                          icon: const Icon(Icons.playlist_add_rounded),
                          label: Text(l.iosNewPlaylist),
                        ),
                      if (_view == _View.playlists && selected == null)
                        TextButton.icon(
                          onPressed: _importing
                              ? null
                              : () => _importPlaylist(index.rows.cast<Map>()),
                          icon: const Icon(Icons.file_download_outlined),
                          label: Text(l.playlistImportFile),
                        ),
                      if (playlist != null)
                        PopupMenuButton<String>(
                          tooltip: l.moreActions,
                          onSelected: (action) =>
                              _managePlaylist(action, playlist, visible),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'rename',
                              child: Text(l.rename),
                            ),
                            if (visible.isNotEmpty)
                              PopupMenuItem(
                                value: 'order',
                                child: Text(l.playlistOrder),
                              ),
                            PopupMenuItem(
                              value: 'export',
                              child: Text(l.playlistExportFile),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text(l.libraryDeletePlaylist),
                            ),
                          ],
                        ),
                      if (selected != null)
                        TextButton.icon(
                          onPressed: () => _selectGroup(null),
                          icon: const Icon(Icons.chevron_left_rounded),
                          label: Text(selected),
                        ),
                    ],
                  ),
                ),
              ),
              if (_view == _View.bands && selected == null) ...[
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: EchoSearchField(
                      controller: _bandSearch,
                      hint: l.bandSearch,
                      maxLength: 256,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
                BandBrowser(
                  controller: _position.controller,
                  tracks: index.tracks,
                  query: _bandSearch.text.trim(),
                  onClear: () => setState(_bandSearch.clear),
                  onOpen: (row) {
                    _bandNames = row.names;
                    _selectGroup(row.band.name);
                  },
                ),
              ] else if (_view == _View.bands || _view == _View.artists)
                if (selected != null)
                  SliverToBoxAdapter(
                    child: Row(
                      children: [
                        Expanded(
                          child: ArtistBands(
                            name: selected,
                            count: visible.length,
                            cover: visible.firstOrNull?.cover,
                          ),
                        ),
                        ArtistBandMenu(selected),
                      ],
                    ),
                  ),
              if (_view == _View.bands && selected == null)
                const SliverToBoxAdapter(child: SizedBox.shrink())
              else if (snapshot.hasError ||
                  (data != null &&
                      index.tracks.isEmpty &&
                      _view != _View.playlists))
                SliverToBoxAdapter(
                  child: Center(
                    child: Text(
                      snapshot.hasError
                          ? l.iosAudioFilesError
                          : l.iosNoAudioFiles,
                    ),
                  ),
                )
              else if (isGrouping && selected == null)
                SliverList.builder(
                  itemCount: groupKeys?.length ?? lists.length,
                  itemBuilder: (context, i) {
                    final String key;
                    final String title;
                    String? subtitle;
                    if (groupKeys == null) {
                      final list = lists[i];
                      key = list['id'] as String;
                      title = list['name'] as String;
                    } else {
                      key = groupKeys[i];
                      final track = groups![key]!.last;
                      title = groupTitle(track);
                      if (_view == _View.albums) {
                        subtitle = index.albumArtist(track);
                      }
                    }
                    return ListTile(
                      title: Text(title),
                      subtitle: subtitle == null || subtitle.isEmpty
                          ? null
                          : Text(subtitle),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _selectGroup(key),
                    );
                  },
                )
              else
                SliverList.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final track = visible[i];
                    final missing = index.unavailable.contains(track.id);
                    return ListTile(
                      title: Text(track.title),
                      subtitle: missing
                          ? Text(l.libraryRepair)
                          : track.artist.isEmpty
                          ? null
                          : Text(track.artist),
                      onTap: missing
                          ? (_importing ? null : () => _relink(track))
                          : () => _playVisible(visible, i, index.unavailable),
                      onLongPress: () => _showTrackActions(
                        track,
                        lists,
                        isCue: index.cueTracks.contains(track.id),
                        hasSelectedLyrics: index.withSelectedLyrics.contains(
                          track.id,
                        ),
                        currentPlaylist: _view == _View.playlists
                            ? group
                            : null,
                        position: playlist == null ? null : i,
                      ),
                      trailing: IconButton(
                        tooltip: l.libraryFavorites,
                        icon: SwapIcon(
                          track.favorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                        ),
                        onPressed: () => _run(
                          () => widget.service.favorite(
                            track.id,
                            !track.favorite,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 110)),
            ],
          ),
        );
      },
    );
  }
}

/// Derived rows are reused while native updates only recent activity or playlists.
class _IosTrackIndex {
  _IosTrackIndex(this.rows, this.favoriteIds) {
    final liked = favoriteIds.cast<String>().toSet();
    for (final row in rows.cast<Map>()) {
      final track = _track(row, liked);
      tracks.add(track);
      byId[track.id] = track;
      if (row['available'] == false) unavailable.add(track.id);
      if (row['isCue'] == true) cueTracks.add(track.id);
      if (row['hasSelectedLyrics'] == true) withSelectedLyrics.add(track.id);
      if (row['albumArtist'] case final String artist when artist.isNotEmpty) {
        _albumArtists[track.id] = artist;
      }
    }
  }

  final List rows;
  final List favoriteIds;
  final tracks = <Track>[];
  final byId = <String, Track>{};
  final unavailable = <String>{};
  final withSelectedLyrics = <String>{};
  final cueTracks = <String>{};
  final _albumArtists = <String, String>{};
  late final favorites = tracks.where((track) => track.favorite).toList();

  late final albums = _group(
    (track) =>
        '${albumArtist(track).toLowerCase()}\u0000${track.album.toLowerCase()}',
  );
  late final artists = _group((track) => track.artist);
  late final albumKeys = albums.keys.toList();
  late final artistKeys = artists.keys.toList();
  List<String>? _bandNames;
  List<Track> _bandTracks = const [];
  List<Track> bandTracks(List<String> names) {
    if (identical(_bandNames, names)) return _bandTracks;
    _bandNames = names;
    final keys = names.map(bandCreditKey).toSet();
    return _bandTracks = [
      for (final t in tracks)
        if (BandLibrary.trackCredits(
          t,
        ).any((name) => keys.contains(bandCreditKey(name))))
          t,
    ];
  }

  String albumArtist(Track track) => _albumArtists[track.id] ?? track.artist;

  Map<String, List<Track>> _group(String Function(Track) keyFor) {
    final result = <String, List<Track>>{};
    for (final track in tracks) {
      (result[keyFor(track)] ??= []).add(track);
    }
    return result;
  }

  List<Track> resolve(Object? ids) => [
    for (final id in ids as List? ?? const []) ?byId[id],
  ];

  static Track _track(Map row, Set<String> favorites) {
    final id = row['id'] as String;
    return Track(
      id: id,
      title: row['title'] as String,
      artist: row['artist'] as String? ?? '',
      album: row['album'] as String? ?? '',
      duration: Duration(milliseconds: row['durationMs'] as int? ?? 0),
      quality: const AudioQuality.lossless(''),
      cover: CoverArt(
        id.hashCode % 360,
        localTrackId: row['hasArtwork'] == true ? id : null,
      ),
      indexKey: '#',
      albumArtist: row['albumArtist'] as String?,
      genre: row['genre'] as String? ?? '',
      favorite: favorites.contains(id),
    );
  }
}
