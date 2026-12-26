import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/page_loader.dart';
import '../../design/swap.dart';
import '../../design/stagger.dart';
import '../../design/cover_art.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_widgets.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../cloud/cloud_directory_page.dart';
import '../connect/connected_device.dart';
import '../player/player_controller.dart';
import '../library/playlist_name_sheet.dart';
import 'navidrome_actions.dart';
import 'navidrome_account.dart';
import 'navidrome_track.dart';
import '../../design/echo_dialog.dart';

class NavidromePage extends StatefulWidget {
  const NavidromePage({
    super.key,
    required this.library,
    required this.source,
    this.detail,
    this.parent,
    this.folder,
  });

  final NavidromeLibrary library;
  final CloudSource source;
  final NavidromeView? detail;
  final NavidromeRow? parent;
  final String? folder;

  @override
  State<NavidromePage> createState() => _NavidromePageState();
}

class _NavidromePageState extends State<NavidromePage> {
  static const _views = [
    NavidromeView.tracks,
    NavidromeView.albums,
    NavidromeView.artists,
    NavidromeView.genres,
    NavidromeView.playlists,
    NavidromeView.favorites,
    NavidromeView.offline,
  ];

  late NavidromeView _view = widget.detail ?? NavidromeView.tracks;
  String? _editedTitle;
  String get _title =>
      _editedTitle ?? widget.parent?.name ?? widget.source.provider.label;
  late int _bitRate = widget.source.bitRate;
  late bool _scrobble = widget.source.scrobble;
  final _rows = <NavidromeRow>[];

  /// 读到的新一页（含首屏）错开淡入，往回滚动时旧行不重播。
  final _reveal = AppendReveal();
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _starred = <String, bool>{};
  List<NavidromeRow> _folders = [];
  late String? _folder = widget.folder;
  String _query = '';
  NavidromeSort _sort = NavidromeSort.alphabeticalByName;
  Object? _error;
  Timer? _searchDelay;
  int _generation = 0;
  int? _next;
  int _scope = 0;
  final _pageEnds = <int, int?>{};
  int _songs = 0;
  NavidromeRow? _playlistMetadata;
  String? _playlistRevision;
  bool _playlistMovable = false;
  bool _loading = true;
  bool _saving = false;

  String get _source => widget.source.id;
  bool get _root => widget.detail == null;
  bool get _playlist => _view == NavidromeView.playlistTracks;
  bool get _editable =>
      _playlist &&
      canEditNavidromePlaylist(
        _playlistMetadata ?? widget.parent!,
        widget.source.username,
      );
  bool get _offline => _view == NavidromeView.offline;
  String get _favoriteKind => switch (_view) {
    NavidromeView.albums ||
    NavidromeView.artistAlbums ||
    NavidromeView.favoriteAlbums => 'album',
    NavidromeView.artists || NavidromeView.favoriteArtists => 'artist',
    _ => 'song',
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load(first: true));
    if (_root) unawaited(_loadFolders());
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadFolders() async {
    try {
      final folders = await widget.library.folders(_source);
      if (mounted) setState(() => _folders = folders);
    } on Exception {
      // Catalog browsing is still available when the server has no folder list.
    }
  }

  Future<void> _load({required bool first}) async {
    if (!first && (_loading || _next == null)) return;
    if (first) _scope++;
    final generation = ++_generation;
    final offset = first ? 0 : _next!;
    setState(() {
      _loading = true;
      _error = null;
      if (first) {
        _rows.clear();
        _starred.clear();
        _pageEnds.clear();
        _songs = 0;
        _next = null;
      }
    });
    try {
      final page = await widget.library.page(
        _source,
        _view,
        key: widget.parent?.key,
        folder: _view == NavidromeView.playlists ? null : _folder,
        query: _query,
        offset: offset,
        sort: _sort,
      );
      if (!mounted || generation != _generation) return;
      if (!first && page.revision != _playlistRevision) {
        _resetPage();
        return;
      }
      setState(() {
        _reveal.mark(_rows.length);
        _rows.addAll(page.entries);
        _next = page.nextOffset != null && page.nextOffset! > offset
            ? page.nextOffset
            : null;
        _songs += page.entries.where((row) => row.song != null).length;
        _pageEnds[_songs] = _next;
        _playlistMetadata = page.playlist;
        _playlistRevision = page.revision;
        _playlistMovable = page.movable;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      if (_root &&
          first &&
          _view == NavidromeView.tracks &&
          error is PlatformException &&
          error.code == 'network') {
        try {
          final offline = await widget.library.page(
            _source,
            NavidromeView.offline,
            query: _query,
          );
          if (!mounted || generation != _generation) return;
          if (offline.entries.isNotEmpty) {
            setState(() {
              _view = NavidromeView.offline;
              _rows.addAll(offline.entries);
              _next = offline.nextOffset;
              _songs = offline.entries.where((row) => row.song != null).length;
              _pageEnds[_songs] = _next;
            });
            return;
          }
        } on Exception {
          // Preserve the original connection error if the local copy is unreadable.
        }
      }
      if (mounted && generation == _generation) setState(() => _error = error);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _searchChanged(String value) {
    final query = value.trim();
    if (query == _query) return;
    _searchDelay?.cancel();
    _query = query;
    _scope++;
    _generation++;
    setState(() {
      _rows.clear();
      _next = null;
      _error = null;
      _loading = true;
    });
    _searchDelay = Timer(const Duration(milliseconds: 220), _resetPage);
  }

  void _resetPage() {
    _searchDelay?.cancel();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_load(first: true));
  }

  Future<void> _open(NavidromeRow row) async {
    final detail = switch (_view) {
      NavidromeView.albums ||
      NavidromeView.favoriteAlbums ||
      NavidromeView.artistAlbums => NavidromeView.albumTracks,
      NavidromeView.artists ||
      NavidromeView.favoriteArtists => NavidromeView.artistAlbums,
      NavidromeView.genres => NavidromeView.genreTracks,
      NavidromeView.playlists => NavidromeView.playlistTracks,
      NavidromeView.offline when row.kind.isNotEmpty =>
        NavidromeView.offlineGroup,
      _ => null,
    };
    if (detail == null) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NavidromePage(
          library: widget.library,
          source: widget.source,
          detail: detail,
          parent: row,
          folder: detail == NavidromeView.genreTracks ? _folder : null,
        ),
      ),
    );
    if (mounted &&
        (changed == true || detail == NavidromeView.playlistTracks)) {
      _resetPage();
    }
  }

  CoverArt _cover(NavidromeRow row) => remoteCover(_source, row);

  void _play(NavidromeRow row) {
    if (_view == NavidromeView.offlineGroup) {
      _change(() async {
        final start = row.index > 400 ? row.index - 400 : 0;
        final scope = _scope;
        final page = await widget.library.offlineQueuePage(
          _source,
          widget.parent!.key,
          start,
        );
        if (!mounted || scope != _scope) return;
        final songs = page.entries;
        final index = songs.indexWhere(
          (item) => item.index == row.index && item.key == row.key,
        );
        if (index >= 0) _playRows(songs, index, page.nextOffset);
      });
      return;
    }
    final songs = _rows.where((entry) => entry.song != null).toList();
    final collection = _playlist || _view == NavidromeView.albumTracks;
    if (collection &&
        (_next != null || songs.length > NavidromeLibrary.playbackQueueLimit)) {
      _change(() async {
        final scope = _scope;
        final revision = _playlistRevision;
        final page = await widget.library.page(
          _source,
          _view,
          key: widget.parent!.key,
          queueIndex: row.index,
        );
        if (!mounted || scope != _scope) return;
        final queue = page.entries
            .where((entry) => entry.song != null)
            .toList();
        final index = queue.indexWhere(
          (entry) => entry.index == row.index && entry.key == row.key,
        );
        if (index < 0 || (_playlist && page.revision != revision)) {
          _resetPage();
          throw PlatformException(
            code: _playlist ? 'navidromePlaylistChanged' : 'folderMissing',
          );
        }
        _playRows(queue, index, page.nextOffset);
      });
      return;
    }
    final index = songs.indexOf(row);
    if (index < 0) return;
    if (collection) {
      _playRows(songs, index, null);
      return;
    }
    final start = songs.length <= 200 ? 0 : (index - 50).clamp(0, index);
    final end = _pageEnds.keys.lastWhere((end) => end <= start + 200);
    _playRows(songs.sublist(start, end), index - start, _pageEnds[end]);
  }

  void _playRows(List<NavidromeRow> songs, int index, int? next) {
    if (index < 0) return;
    context
        .getInheritedWidgetOfExactType<ConnectedDevice>()
        ?.controller
        ?.setRemoteMode(false);
    final player = PlayerScope.read(context);
    player.playCloudEntries(
      _source,
      [
        for (final item in songs)
          (
            navidromeTrack(_source, item, favorite: _starred[item.key]),
            item.song!,
          ),
      ],
      index,
      entireQueue: true,
      continuation: next == null
          ? null
          : {
              'view': _view.name,
              'key': ?widget.parent?.key,
              'folder': ?_folder,
              'query': _query,
              'sort': _sort.name,
              'revision': ?_playlistRevision,
              'cursor': next,
            },
    );
  }

  Future<void> _change(Future<void> Function() run) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await run();
    } catch (error) {
      if (mounted) showEchoToast(context, cloudError(context, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleStar(NavidromeRow row) => _change(() async {
    final starred = !(_starred[row.key] ?? row.starred);
    await widget.library.change(
      _source,
      starred ? NavidromeChange.star : NavidromeChange.unstar,
      song: row.key,
      kind: _favoriteKind,
    );
    if (!mounted) return;
    setState(() => _starred[row.key] = starred);
    if ({
      NavidromeView.favorites,
      NavidromeView.favoriteAlbums,
      NavidromeView.favoriteArtists,
    }.contains(_view)) {
      _resetPage();
    }
  });

  Future<void> _makePlaylist({String? song, String? newName}) async {
    final name =
        newName ??
        await askPlaylistName(
          context,
          maxLength: 256,
          sourceName: navidromePlaylistSource(widget.source),
        );
    if (!mounted || name == null) return;
    await _change(() async {
      await widget.library.change(
        _source,
        NavidromeChange.createPlaylist,
        name: name,
        song: song,
      );
      if (!mounted) return;
      showEchoToast(context, context.l10n.navidromeSavedOnServer);
      if (_view == NavidromeView.playlists) _resetPage();
    });
  }

  Future<void> _addSong(NavidromeRow row) async {
    final choice = await pickNavidromePlaylist(
      context,
      widget.library,
      widget.source,
    );
    if (!mounted || choice == null) return;
    if (choice.newName case final name?) {
      await _makePlaylist(song: row.key, newName: name);
      return;
    }
    await _change(() async {
      await widget.library.change(
        _source,
        NavidromeChange.addSong,
        key: choice.id,
        song: row.key,
      );
      if (mounted) showEchoToast(context, context.l10n.navidromeSavedOnServer);
    });
  }

  Future<void> _removeSong(NavidromeRow row) => _change(() async {
    try {
      await widget.library.change(
        _source,
        NavidromeChange.removeSong,
        key: widget.parent!.key,
        song: row.key,
        index: row.index,
        editRevision: _playlistRevision,
      );
    } finally {
      if (mounted) _resetPage();
    }
  });

  Future<void> _managePlaylist(bool delete) async {
    if (delete) {
      if (await confirmNavidromeDelete(context, _title) != true || !mounted) {
        return;
      }
      await _change(() async {
        await widget.library.change(
          _source,
          NavidromeChange.deletePlaylist,
          key: widget.parent!.key,
        );
        if (mounted) Navigator.of(context).pop(true);
      });
      return;
    }
    final metadata = _playlistMetadata ?? widget.parent!;
    final data = await navidromePlaylistOptions(
      context,
      _title,
      metadata.comment,
      metadata.public,
    );
    if (data == null || !mounted) return;
    await _change(() async {
      await widget.library.change(
        _source,
        NavidromeChange.renamePlaylist,
        key: widget.parent!.key,
        name: data.name,
        comment: data.comment,
        public: data.public,
      );
      if (!mounted) return;
      setState(() => _editedTitle = data.name);
      _resetPage();
    });
  }

  Future<void> _moveSong(NavidromeRow row, int offset) => _change(() async {
    try {
      await widget.library.change(
        _source,
        NavidromeChange.moveSong,
        key: widget.parent!.key,
        song: row.key,
        index: row.index,
        destination: row.index + offset,
        editRevision: _playlistRevision,
      );
    } finally {
      if (mounted) _resetPage();
    }
  });

  Future<void> _settings() async {
    final settings = await navidromeSettings(context, _bitRate, _scrobble);
    if (!mounted || settings == null) return;
    await _change(() async {
      await widget.library.settings(
        _source,
        bitRate: settings.bitRate,
        scrobble: settings.scrobble,
      );
      if (!mounted) return;
      setState(() {
        _bitRate = settings.bitRate;
        _scrobble = settings.scrobble;
      });
    });
  }

  Future<void> _offlineSong(NavidromeRow row) => _change(() async {
    await widget.library.offline(_source, row.key, !_offline);
    if (!mounted) return;
    if (_offline) {
      _resetPage();
    } else {
      showEchoToast(context, context.l10n.parityAvailableOffline);
    }
  });

  Future<void> _offlineList() =>
      _downloadGroup(widget.parent!, _playlist ? 'playlist' : 'album');

  Future<void> _offlineSettings() async {
    NavidromeOfflinePolicy? current;
    await _change(() async {
      current = await widget.library.offlinePolicy(_source);
    });
    final initial = current;
    if (initial == null || !mounted) return;
    final policy = await navidromeOfflineOptions(context, initial);
    if (policy == null || !mounted) return;
    await _change(() async {
      await widget.library.offlinePolicy(_source, policy: policy);
      if (mounted && _offline) _resetPage();
    });
  }

  Future<void> _downloadGroup(NavidromeRow row, String kind) =>
      _change(() async {
        try {
          final result = await widget.library.downloadOfflineGroup(
            _source,
            kind,
            row.remoteKey.isEmpty ? row.key : row.remoteKey,
            row.name,
          );
          if (mounted) {
            showEchoToast(
              context,
              context.l10n.navidromeOfflineProgress(result.ready, result.total),
            );
          }
        } finally {
          if (mounted && _offline) _resetPage();
        }
      });

  Future<void> _removeGroup(NavidromeRow row) async {
    final l10n = context.l10n;
    final confirmed = await showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.navidromeOfflineRemoveGroup),
        content: Text(
          row.kind == 'favorites' ? l10n.navidromeFavorites : row.name,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _change(() async {
      await widget.library.removeOfflineGroup(_source, row.key);
      if (mounted) _resetPage();
    });
  }

  Future<void> _storage() => _change(() async {
    final l10n = context.l10n;
    final library = widget.library;
    final current = await library.offlineLocation(_source);
    if (!mounted) return;
    final command = await showEchoDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.navidromeOfflineDirectory),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              '${current ?? l10n.navidromeOfflinePrivate}\n${l10n.navidromeOfflineDirectoryHelp}',
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'choose'),
            child: Text(l10n.navidromeOfflineChoose),
          ),
          if (current != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'private'),
              child: Text(l10n.navidromeOfflinePrivate),
            ),
        ],
      ),
    );
    if (!mounted || command == null) return;
    try {
      await library.offlineLocation(_source, command: command);
    } on PlatformException catch (error) {
      if (error.code != 'cancelled') rethrow;
    }
  });

  Widget _groupMenu(NavidromeRow row) => PopupMenuButton<bool>(
    enabled: !_saving,
    onSelected: (remove) =>
        remove ? _removeGroup(row) : _downloadGroup(row, row.kind),
    itemBuilder: (_) => [
      PopupMenuItem(
        value: false,
        child: Text(context.l10n.navidromeOfflineUpdateGroup),
      ),
      PopupMenuItem(value: true, child: Text(context.l10n.remove)),
    ],
  );

  Future<void> _rate(NavidromeRow row) async {
    final rating = await showEchoDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.parityRating),
        children: [
          for (var stars = 0; stars <= 5; stars++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, stars),
              child: Text(stars == 0 ? context.l10n.remove : '★' * stars),
            ),
        ],
      ),
    );
    if (!mounted || rating == null) return;
    await _change(() async {
      await widget.library.change(
        _source,
        NavidromeChange.rate,
        song: row.key,
        rating: rating,
      );
      if (mounted) _resetPage();
    });
  }

  void _openExtras(String action) {
    if (action == 'zconnect') {
      _change(() async {
        await openNavidromeZConnect(
          context,
          widget.library,
          widget.source.endpoint,
        );
        if (mounted) _resetPage();
      });
      return;
    }
    if (action == 'index') {
      final index = CloudIndexLibrary.device;
      final cloud = CloudLibrary.device;
      if (index != null && cloud != null) {
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => CloudDirectoryPage(
              library: cloud,
              source: widget.source,
              index: index,
            ),
          ),
        );
      }
      return;
    }
    final account = NavidromeAccountView.values
        .where((view) => view.name == action)
        .firstOrNull;
    if (account != null) {
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => NavidromeAccountPage(
            library: widget.library,
            source: _source,
            view: account,
          ),
        ),
      );
      return;
    }
    final view = NavidromeView.values.byName(action);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => NavidromePage(
          library: widget.library,
          source: widget.source,
          detail: view,
        ),
      ),
    );
  }

  String _label(AppLocalizations l10n, NavidromeView view) => switch (view) {
    NavidromeView.tracks => l10n.tracks,
    NavidromeView.albums => l10n.albums,
    NavidromeView.artists => l10n.navidromeArtists,
    NavidromeView.genres => l10n.genre,
    NavidromeView.playlists => l10n.playlists,
    NavidromeView.offline => l10n.parityOffline,
    _ => l10n.navidromeFavorites,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0x00000000),
        title: Text(switch (_view) {
          NavidromeView.favoriteAlbums => l10n.parityFavoriteAlbums,
          NavidromeView.favoriteArtists => l10n.parityFavoriteArtists,
          NavidromeView.offlineGroup when widget.parent?.kind == 'favorites' =>
            l10n.navidromeFavorites,
          NavidromeView.offline when !_root => l10n.parityOffline,
          _ => _title,
        }),
        actions: [
          if (_root)
            PopupMenuButton<String>(
              tooltip: l10n.parityAccount,
              onSelected: _openExtras,
              itemBuilder: (_) => [
                if (CloudIndexLibrary.device != null)
                  PopupMenuItem(
                    value: 'index',
                    child: Text(l10n.cloudIndexedLibrary),
                  ),
                if (navidromeZConnectAddress(widget.source.endpoint))
                  PopupMenuItem(
                    value: 'zconnect',
                    child: Text(l10n.navidromeZConnect),
                  ),
                for (final view in NavidromeAccountView.values)
                  PopupMenuItem(
                    value: view.name,
                    child: Text(navidromeAccountTitle(l10n, view)),
                  ),
                PopupMenuItem(
                  value: 'favoriteAlbums',
                  child: Text(l10n.parityFavoriteAlbums),
                ),
                PopupMenuItem(
                  value: 'favoriteArtists',
                  child: Text(l10n.parityFavoriteArtists),
                ),
              ],
              icon: const Icon(Icons.account_circle_outlined),
            ),
          if (_playlist || _view == NavidromeView.albumTracks)
            IconButton(
              tooltip: _playlist
                  ? l10n.navidromeOfflinePlaylist
                  : l10n.navidromeOfflineAlbum,
              onPressed: _saving ? null : _offlineList,
              icon: const Icon(Icons.download_outlined),
            ),
          if (_offline)
            IconButton(
              tooltip: l10n.navidromeOfflineDirectory,
              onPressed: _saving ? null : _storage,
              icon: const Icon(Icons.folder_open_outlined),
            ),
          if (_root || _offline)
            IconButton(
              tooltip: _offline ? l10n.navidromeOfflineSettings : l10n.settings,
              onPressed: _saving
                  ? null
                  : _offline
                  ? _offlineSettings
                  : _settings,
              icon: const Icon(Icons.tune_rounded),
            ),
          if (_view == NavidromeView.playlists)
            IconButton(
              tooltip: l10n.newPlaylist,
              onPressed: _saving ? null : _makePlaylist,
              icon: const Icon(Icons.add_rounded),
            ),
          if (!_root || _view == NavidromeView.favorites)
            if (_rows.firstOrNull?.song != null)
              IconButton(
                tooltip: l10n.navidromePlayList,
                onPressed: () => _play(_rows.first),
                icon: const Icon(Icons.play_arrow_rounded),
              ),
          if (_editable)
            PopupMenuButton<bool>(
              onSelected: _managePlaylist,
              enabled: !_saving,
              itemBuilder: (_) => [
                PopupMenuItem(value: false, child: Text(l10n.rename)),
                PopupMenuItem(
                  value: true,
                  child: Text(l10n.navidromeDeletePlaylist),
                ),
              ],
            ),
          IconButton(
            tooltip: l10n.cloudRefresh,
            onPressed: _loading ? null : _resetPage,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_root) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 8,
                children: [
                  for (final view in _views)
                    ChoiceChip(
                      label: Text(_label(l10n, view)),
                      selected: _view == view,
                      onSelected: (_) {
                        if (_view == view) return;
                        setState(() => _view = view);
                        _resetPage();
                      },
                    ),
                ],
              ),
            ),
          ],
          if (_root || _offline)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _search,
                maxLength: 256,
                textInputAction: TextInputAction.search,
                onChanged: _searchChanged,
                decoration: InputDecoration(
                  counterText: '',
                  hintText: _offline
                      ? l10n.navidromeOfflineSearch
                      : l10n.searchLibrary,
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
          if (_root) ...[
            // 换视图时，媒体库与排序这一行展开或收起。
            ExpandReveal(
              open:
                  (_folders.isNotEmpty &&
                      _view != NavidromeView.playlists &&
                      !_offline) ||
                  (_view == NavidromeView.albums && _query.isEmpty),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  children: [
                    if (_folders.isNotEmpty &&
                        _view != NavidromeView.playlists &&
                        !_offline)
                      PopupMenuButton<String>(
                        initialValue: _folder ?? '',
                        onSelected: (key) {
                          setState(() => _folder = key.isEmpty ? null : key);
                          _resetPage();
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: '',
                            child: Text(l10n.navidromeAllLibraries),
                          ),
                          for (final folder in _folders)
                            PopupMenuItem(
                              value: folder.key,
                              child: Text(folder.name),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _folders
                                    .where((f) => f.key == _folder)
                                    .firstOrNull
                                    ?.name ??
                                l10n.navidromeAllLibraries,
                          ),
                        ),
                      ),
                    if (_view == NavidromeView.albums && _query.isEmpty)
                      PopupMenuButton<NavidromeSort>(
                        initialValue: _sort,
                        onSelected: (sort) {
                          setState(() => _sort = sort);
                          _resetPage();
                        },
                        itemBuilder: (_) => [
                          for (final sort in NavidromeSort.values)
                            PopupMenuItem(
                              value: sort,
                              child: Text(navidromeSortLabel(l10n, sort)),
                            ),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(navidromeSortLabel(l10n, _sort)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          BusyBar(busy: _saving),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(first: true),
              child: ListView.builder(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  10,
                  2,
                  10,
                  MediaQuery.paddingOf(context).bottom + 12,
                ),
                itemCount: _rows.length + 1,
                itemBuilder: (context, index) {
                  if (index == _rows.length) {
                    // 读取中、出错、加载更多、空列表之间淡入淡出。
                    return Swap(
                      resize: true,
                      alignment: Alignment.topCenter,
                      child: _footer(context),
                    );
                  }
                  final row = _rows[index];
                  final song = row.song;
                  return _reveal.wrap(
                    index,
                    ListTile(
                      key: ValueKey((row.key, row.index)),
                      leading: _view == NavidromeView.genres
                          ? const SizedBox.square(
                              dimension: 46,
                              child: Icon(Icons.category_outlined),
                            )
                          : SizedBox.square(
                              dimension: 46,
                              child: CoverImage(_cover(row), radius: 7),
                            ),
                      title: Text(
                        song?.title ??
                            (row.kind == 'favorites'
                                ? l10n.navidromeFavorites
                                : row.name),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: _subtitle(row),
                      onTap: song == null ? () => _open(row) : () => _play(row),
                      trailing: row.kind.isNotEmpty && _offline
                          ? _groupMenu(row)
                          : _offline && row.state == 'group-only'
                          ? null
                          : song == null && _favoriteKind == 'song'
                          ? const Icon(Icons.chevron_right_rounded)
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.navidromeToggleFavorite,
                                  onPressed: _saving
                                      ? null
                                      : () => _toggleStar(row),
                                  icon: SwapIcon(
                                    (_starred[row.key] ?? row.starred)
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                  ),
                                ),
                                if (song != null)
                                  PopupMenuButton<String>(
                                    enabled: !_saving,
                                    onSelected: (action) {
                                      switch (action) {
                                        case 'add':
                                          _addSong(row);
                                        case 'remove':
                                          _removeSong(row);
                                        case 'rate':
                                          _rate(row);
                                        case 'up':
                                          _moveSong(row, -1);
                                        case 'down':
                                          _moveSong(row, 1);
                                        default:
                                          _offlineSong(row);
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'add',
                                        child: Text(l10n.addToPlaylist),
                                      ),
                                      PopupMenuItem(
                                        value: 'rate',
                                        child: Text(l10n.parityRating),
                                      ),
                                      PopupMenuItem(
                                        value: 'offline',
                                        child: Text(
                                          _offline
                                              ? l10n.remove
                                              : l10n.parityDownload,
                                        ),
                                      ),
                                      if (_editable &&
                                          _playlistMovable &&
                                          row.index > 0)
                                        PopupMenuItem(
                                          value: 'up',
                                          child: Text(l10n.parityMoveUp),
                                        ),
                                      if (_editable &&
                                          _playlistMovable &&
                                          (row.index < _rows.last.index ||
                                              _next != null))
                                        PopupMenuItem(
                                          value: 'down',
                                          child: Text(l10n.parityMoveDown),
                                        ),
                                      if (_editable)
                                        PopupMenuItem(
                                          value: 'remove',
                                          child: Text(l10n.navidromeRemoveSong),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _subtitle(NavidromeRow row) {
    if (_offline && row.kind.isNotEmpty) {
      final l10n = context.l10n;
      final title = switch (row.kind) {
        'favorites' => l10n.navidromeOfflineSyncFavorites,
        'playlist' => l10n.playlist,
        _ => l10n.navidromeOfflineAlbumLabel,
      };
      return Text(
        '$title · ${l10n.navidromeOfflineProgress(row.readyCount, row.songCount)}',
      );
    }
    final song = row.song;
    final parts = [
      if (song?.artist case final artist? when artist.isNotEmpty) artist,
      if (song?.album case final album? when album.isNotEmpty) album,
      if (song == null && row.artist.isNotEmpty) row.artist,
      if (row.year > 0 && song == null) '${row.year}',
      if (row.rating > 0) '${row.rating} ★',
    ];
    return parts.isEmpty
        ? null
        : Text(parts.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis);
  }

  Widget _footer(BuildContext context) {
    if (_loading) {
      return const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return BroadcastFeedback(
        key: const ValueKey('error'),
        cloudError(context, _error),
        onRetry: () => _load(first: _next == null),
      );
    }
    if (_next != null) {
      return PageLoader(
        key: ValueKey((_generation, _next)),
        load: () => _load(first: false),
      );
    }
    return _rows.isEmpty
        ? BroadcastFeedback(
            key: const ValueKey('empty'),
            context.l10n.navidromeEmpty,
            icon: Icons.inbox_outlined,
          )
        : const SizedBox(key: ValueKey('end'), width: double.infinity);
  }
}
