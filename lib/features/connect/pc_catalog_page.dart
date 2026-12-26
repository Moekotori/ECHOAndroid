import 'dart:async';

import '../../design/empty_state.dart';
import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../bands/artist_bands.dart';
import '../bands/band_browser.dart';
import '../library/format_badge.dart';
import '../library/library_tabs.dart';
import '../library/track.dart';
import '../library/device_playlist_order_page.dart';
import '../library/playlist_action_sheet.dart';
import '../library/playlist_name_sheet.dart';
import '../player/player_controller.dart';
import 'link_song_actions.dart';
import 'pc_catalog_playback.dart';
import 'pc_playlist_order.dart';
import 'pc_playlist_picker.dart';
import 'remote_controller.dart';

class PcCatalogPage extends StatefulWidget {
  const PcCatalogPage({
    super.key,
    required this.session,
    required this.remote,
    this.phone,
    this.library,
    this.parent,
    this.parentKind,
    this.embedded = false,
    this.pickTrack = false,
  });

  final CompanionSession session;
  final RemoteController remote;
  final PlayerController? phone;
  final LocalMusicLibrary? library;
  final LinkCatalogEntry? parent;
  final LinkCatalogParent? parentKind;
  final bool embedded;
  final bool pickTrack;

  @override
  State<PcCatalogPage> createState() => _PcCatalogPageState();
}

class _PcCatalogPageState extends State<PcCatalogPage> {
  final _search = TextEditingController();
  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  late final _memory = PageMemory.maybeOf(context);
  late final _deviceId = widget.session.currentDevice?.id;
  late final _memoryKey =
      'pc/${Uri.encodeComponent(_deviceId ?? '')}/${widget.parentKind?.name ?? 'root'}/${Uri.encodeComponent(widget.parent?.id ?? '')}';
  String _sortKey(LinkCatalogKind kind) => '$_memoryKey/${kind.name}/sort';
  final _rows = <LinkCatalogEntry>[];
  final _pages = <LinkCatalogPage>[];

  /// 读到的新一页（含首屏）错开淡入，往回滚动时旧行不重播。
  final _reveal = AppendReveal();
  Timer? _debounce;
  LinkCatalogKind _kind = LinkCatalogKind.songs;
  final _sorts = <LinkCatalogKind, String?>{};
  String? get _sort => _sorts[_kind];
  bool _supportsSorting = false;
  int _request = 0;
  int? _next;
  bool _loading = true, _failed = false, _busy = false;
  String? _playlistTitle;
  Completer<void>? _cancel;
  Completer<void>? _browseCancel;

  String _entryTitle(AppLocalizations strings, LinkCatalogEntry entry) =>
      entry.kind == 'artist' ? strings.pcArtist(entry.title) : entry.title;

  bool get _connected =>
      identical(widget.remote.companion, widget.session) &&
      widget.remote.connectedDevice != null;
  bool get _player => widget.session.currentDevice?.canControlPlayback == true;
  bool get _canEditPlaylists =>
      !widget.pickTrack &&
      _connected &&
      widget.session.currentDevice?.authorization == LinkAuthorization.paired &&
      widget.session.currentDevice?.capabilities['playlistEditing'] == true;
  bool get _editablePlaylist =>
      _canEditPlaylists && widget.parent?.editablePlaylist == true;
  bool get _transfers =>
      _player &&
      widget.session.transfers.hasStorage &&
      widget.session.currentDevice?.canTransferSongs == true;

  /// 电脑曲库首页的分类，顺序和显示与否跟本机曲库一样来自设置「曲库标签」。
  List<LinkCatalogKind> _rootKinds = LinkCatalogKind.values;

  /// 首次加载等到读出标签设置之后，免得先查一个已被隐藏的分类。
  bool _started = false;

  /// 没记住上次的分类时，打开排在最前的分类。
  bool _openFirstTab = true;

  static LinkCatalogKind _linkKind(LibraryTab tab) => switch (tab) {
    LibraryTab.tracks => LinkCatalogKind.songs,
    LibraryTab.playlists => LinkCatalogKind.playlists,
    LibraryTab.albums => LinkCatalogKind.albums,
    LibraryTab.artists => LinkCatalogKind.artists,
    LibraryTab.bands => LinkCatalogKind.bands,
    LibraryTab.genres => LinkCatalogKind.genres,
    LibraryTab.folders => LinkCatalogKind.folders,
    LibraryTab.liked => LinkCatalogKind.liked,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    var hidden = false;
    if (widget.parentKind == null) {
      _rootKinds = widget.pickTrack
          ? [LinkCatalogKind.songs]
          : [
              for (final tab in LibraryTabLayout.maybeOf(context).visibleWhere(
                (tab) =>
                    tab != LibraryTab.bands ||
                    widget.session.currentDevice?.capabilities['bandCatalog'] ==
                        true,
              ))
                _linkKind(tab),
            ];
      // 当前分类在设置里被隐藏时，落到第一个仍显示的分类。
      hidden = !_rootKinds.contains(_kind);
      if (hidden || (!_started && _openFirstTab)) {
        _kind = _rootKinds.first;
        _supportsSorting = false;
      }
    }
    if (!_started) {
      _started = true;
      _load();
    } else if (hidden) {
      _load();
    }
  }

  @override
  void initState() {
    super.initState();
    if (_deviceId != null && widget.parent == null) {
      final remembered = _memory?.choice(
        '$_memoryKey/kind',
        LinkCatalogKind.values,
      );
      _kind = remembered ?? _kind;
      _openFirstTab = remembered == null;
    }
    if (_deviceId != null) {
      for (final kind in LinkCatalogKind.values) {
        _sorts[kind] = _memory?.read<String>(_sortKey(kind));
      }
    }
    _scroll.addListener(_loadNextIfNearEnd);
  }

  void _loadNextIfNearEnd() {
    final next = _next;
    if (!mounted ||
        !_connected ||
        _position.restoring ||
        _loading ||
        _failed ||
        next == null ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions ||
        _scroll.position.extentAfter > 360) {
      return;
    }
    unawaited(_load(next));
  }

  Future<void> _load([int page = 1]) async {
    _debounce?.cancel();
    _stopBrowse();
    if (_kind == LinkCatalogKind.bands) {
      _request++;
      setState(() {
        _rows.clear();
        _pages.clear();
        _next = null;
        _loading = _failed = _supportsSorting = false;
      });
      return;
    }
    final abort = _browseCancel = Completer<void>();
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      if (page == 1) {
        _pages.clear();
        _rows.clear();
        _next = null;
      }
    });
    try {
      final result = await widget.session.catalog.browse(
        kind: _kind,
        page: page,
        query: _search.text.trim(),
        sort: _sort,
        parentKind: widget.parentKind,
        parentId: widget.parent?.id,
        abort: abort.future,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _reveal.mark(_rows.length);
        _pages.add(result);
        _rows.addAll(result.entries);
        _supportsSorting = result.supportsSorting;
        _next =
            result.hasNext && result.entries.isNotEmpty && result.page == page
            ? page + 1
            : null;
      });
    } on Exception {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (identical(_browseCancel, abort)) _browseCancel = null;
      if (mounted && request == _request) {
        setState(() => _loading = false);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _loadNextIfNearEnd(),
        );
      }
    }
  }

  void _stopBrowse() {
    _browseCancel?.complete();
    _browseCancel = null;
  }

  void _open(LinkCatalogEntry entry) {
    if (entry.kind == 'track') {
      if (widget.pickTrack) {
        Navigator.pop(context, entry.id);
        return;
      }
      unawaited(
        _play(
          entry,
          onPc: _player && (widget.phone == null || widget.remote.remoteMode),
        ),
      );
      return;
    }
    final parent = switch (entry.kind) {
      'album' => LinkCatalogParent.album,
      'artist' => LinkCatalogParent.artist,
      'folder' => LinkCatalogParent.folder,
      'genre' => LinkCatalogParent.genre,
      'playlist' => LinkCatalogParent.playlist,
      _ => null,
    };
    if (parent == null) return;
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PcCatalogPage(
              session: widget.session,
              remote: widget.remote,
              phone: widget.phone,
              library: widget.library,
              parent: entry,
              parentKind: parent,
            ),
          ),
        )
        .then((_) {
          if (mounted &&
              _canEditPlaylists &&
              _kind == LinkCatalogKind.playlists) {
            _load();
          }
        });
  }

  Future<void> _createPlaylist() async {
    final name = await askPlaylistName(context);
    if (!mounted || !_canEditPlaylists || name == null) return;
    await _run((_) async {
      await widget.session.catalog.editPlaylist('create', name: name);
      if (mounted && _connected) await _load();
    });
  }

  Future<void> _managePlaylist(String action) async {
    final playlist = widget.parent;
    if (!_editablePlaylist || playlist == null) return;
    final current = _playlistTitle ?? playlist.title;
    final catalog = widget.session.catalog;
    switch (action) {
      case 'add':
        final session = widget.session;
        final device = session.currentDevice?.id;
        bool currentSession() =>
            mounted &&
            _editablePlaylist &&
            identical(widget.session, session) &&
            session.currentDevice?.id == device &&
            widget.parent?.id == playlist.id;
        await pickPcPlaylistTracks(
          context,
          session,
          playlist.id,
          current,
          currentSession,
        );
        if (currentSession()) await _load();
      case 'rename':
        final name = await askPlaylistName(context, current: current);
        if (!mounted || !_editablePlaylist || name == null) return;
        await _run((_) async {
          await catalog.editPlaylist('rename', id: playlist.id, name: name);
          if (mounted && _connected) setState(() => _playlistTitle = name);
        });
      case 'order':
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => PlaylistOrderPage(
              artistLabel: (context, artist) => context.l10n.pcArtist(artist),
              source: PcPlaylistOrder(
                catalog,
                playlist.id,
                onSaved: () {
                  if (mounted && _editablePlaylist) unawaited(_load());
                },
              ),
            ),
          ),
        );
      case 'delete':
        if (!await confirmPlaylistDelete(context, name: current) ||
            !mounted ||
            !_editablePlaylist) {
          return;
        }
        await _run((_) async {
          await catalog.editPlaylist('delete', id: playlist.id);
          if (mounted && _connected) Navigator.pop(context);
        });
    }
  }

  Future<void> _removePlaylistItem(LinkCatalogEntry row) => _run((_) async {
    await widget.session.catalog.editPlaylist(
      'remove',
      id: widget.parent!.id,
      itemId: row.playlistItemId,
    );
    if (mounted && _connected) await _load();
  });

  Future<void> _play(
    LinkCatalogEntry entry, {
    required bool onPc,
    bool selectOutput = false,
  }) => _run((cancel) async {
    final page = _pages.firstWhere((p) => p.entries.contains(entry));
    final session = widget.session;
    bool current() =>
        mounted &&
        _connected &&
        identical(widget.session, session) &&
        _pages.contains(page);
    await PcCatalogPlayback(
      kind: _kind,
      query: _search.text.trim(),
      sort: _sort,
      parentKind: widget.parentKind,
      parentId: widget.parent?.id,
    ).play(
      session: session,
      page: page,
      track: entry,
      current: current,
      phone: onPc ? null : widget.phone!,
      loaded: _pages,
      abort: cancel,
    );
    if (!current()) return;
    if (selectOutput) widget.remote.setRemoteMode(onPc);
    if (onPc) widget.remote.refresh();
  });

  Future<void> _run(Future<void> Function(Future<void> cancel) action) async {
    if (_busy || !_connected) return;
    final cancel = _cancel = Completer<void>();
    setState(() => _busy = true);
    try {
      await action(cancel.future);
    } on Exception catch (error) {
      if (mounted && !cancel.isCompleted) {
        showEchoToast(
          context,
          error is LinkException && error.code == 'hqplayer_unavailable'
              ? context.l10n.linkHqPlayerUnavailable
              : context.l10n.linkFailure,
        );
      }
    } finally {
      if (!cancel.isCompleted) cancel.complete();
      _cancel = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download(LinkCatalogEntry track) => _run((cancel) async {
    await widget.session.transfers.downloadToPhone(
      track.id,
      cancel: cancel,
      title: track.title,
    );
    if (widget.library case final library?) {
      unawaited(refreshAfterLinkDownload(library));
    }
    if (mounted) showEchoToast(context, context.l10n.linkTrackSaved);
  });

  @override
  void dispose() {
    if (_cancel case final cancel? when !cancel.isCompleted) cancel.complete();
    _stopBrowse();
    _debounce?.cancel();
    _search.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final next = _next;
    final query = _search.text.trim();
    _position.restore(
      context,
      '$_memoryKey/${_kind.name}/${Uri.encodeComponent(query)}',
      ready: !_loading && !_failed,
      persist: _deviceId != null && query.isEmpty,
      loadMore: next == null || !_connected ? null : () => _load(next),
    );
    final l10n = context.l10n;
    final labels = {
      LinkCatalogKind.songs: l10n.tracks,
      LinkCatalogKind.albums: l10n.albums,
      LinkCatalogKind.artists: l10n.libraryArtists,
      LinkCatalogKind.bands: l10n.libraryBands,
      LinkCatalogKind.folders: l10n.folders,
      LinkCatalogKind.genres: l10n.genre,
      LinkCatalogKind.playlists: l10n.playlists,
      LinkCatalogKind.liked: l10n.libraryFavorites,
    };
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) {
        final body = _catalogBody(context, labels);
        if (widget.embedded) {
          return Material(type: MaterialType.transparency, child: body);
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(
              _playlistTitle ??
                  (widget.parent != null
                      ? _entryTitle(l10n, widget.parent!)
                      : widget.pickTrack
                      ? l10n.playlistAddSongs
                      : l10n.linkBrowsePc),
            ),
            actions: [
              if (_player && _connected && widget.phone != null)
                PopupMenuButton<bool>(
                  tooltip: l10n.linkPlayHere,
                  initialValue: widget.remote.remoteMode,
                  onSelected: widget.remote.setRemoteMode,
                  itemBuilder: (_) => [
                    PopupMenuItem(value: false, child: Text(l10n.linkPlayHere)),
                    PopupMenuItem(value: true, child: Text(l10n.linkPlayThere)),
                  ],
                ),
            ],
          ),
          body: body,
        );
      },
    );
  }

  Widget _catalogBody(
    BuildContext context,
    Map<LinkCatalogKind, String> labels,
  ) {
    final l10n = context.l10n;
    final kinds = switch (widget.parentKind) {
      null => _rootKinds,
      LinkCatalogParent.folder => const [
        LinkCatalogKind.folders,
        LinkCatalogKind.songs,
      ],
      _ => const <LinkCatalogKind>[],
    };
    return SafeArea(
      top: false,
      child: !_connected
          ? Center(child: Text(l10n.remoteConnectionInterrupted))
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: _search,
                    maxLength: 256,
                    decoration: InputDecoration(
                      labelText: _kind == LinkCatalogKind.bands
                          ? l10n.bandSearch
                          : l10n.searchLibrary,
                      prefixIcon: const Icon(Icons.search),
                      counterText: '',
                      suffixIcon:
                          _supportsSorting && _kind != LinkCatalogKind.folders
                          ? PopupMenuButton<String>(
                              icon: const Icon(Icons.sort_rounded),
                              tooltip: l10n.sort,
                              initialValue: _sort ?? 'titleAsc',
                              onSelected: (sort) {
                                _sorts[_kind] = sort == 'titleAsc'
                                    ? null
                                    : sort;
                                if (_deviceId != null) {
                                  _memory?.write(_sortKey(_kind), _sort);
                                }
                                _position.reset();
                                _debounce?.cancel();
                                _load();
                              },
                              itemBuilder: (_) {
                                final songs =
                                    _kind == LinkCatalogKind.songs ||
                                    _kind == LinkCatalogKind.liked;
                                final choices = <String, String>{
                                  'titleAsc': '${l10n.name} ↑',
                                  'titleDesc': '${l10n.name} ↓',
                                  if (songs ||
                                      _kind == LinkCatalogKind.albums) ...{
                                    'artist': '${l10n.artist} ↑',
                                    'artistDesc': '${l10n.artist} ↓',
                                    'yearAsc': '${l10n.releaseYear} ↑',
                                    'yearDesc': '${l10n.releaseYear} ↓',
                                  },
                                  if (songs) ...{
                                    'durationAsc': '${l10n.duration} ↑',
                                    'durationDesc': '${l10n.duration} ↓',
                                    'codecAsc': l10n.fileFormat,
                                    'recent': l10n.recentlyAdded,
                                  } else ...{
                                    'trackCountAsc': '${l10n.numberOfTracks} ↑',
                                    'trackCountDesc':
                                        '${l10n.numberOfTracks} ↓',
                                  },
                                };
                                return [
                                  for (final choice in choices.entries)
                                    PopupMenuItem(
                                      value: choice.key,
                                      child: Text(choice.value),
                                    ),
                                ];
                              },
                            )
                          : null,
                    ),
                    onChanged: (_) {
                      if (_kind == LinkCatalogKind.bands) {
                        _debounce?.cancel();
                        _debounce = Timer(
                          const Duration(milliseconds: 180),
                          _load,
                        );
                        return;
                      }
                      _request++;
                      _stopBrowse();
                      setState(() {
                        _pages.clear();
                        _rows.clear();
                        _next = null;
                        _failed = false;
                        _loading = true;
                      });
                      _debounce?.cancel();
                      _debounce = Timer(
                        const Duration(milliseconds: 250),
                        _load,
                      );
                    },
                  ),
                ),
                if (kinds.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        for (final kind in kinds)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: ChoiceChip(
                              label: Text(labels[kind]!),
                              selected: _kind == kind,
                              onSelected: (_) {
                                if (_kind == kind) return;
                                _kind = kind;
                                if (_deviceId != null) {
                                  _memory?.write('$_memoryKey/kind', kind.name);
                                }
                                _supportsSorting = false;
                                _debounce?.cancel();
                                _load();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_canEditPlaylists &&
                    widget.parentKind == null &&
                    _kind == LinkCatalogKind.playlists)
                  TextButton.icon(
                    onPressed: _busy ? null : _createPlaylist,
                    icon: const Icon(Icons.playlist_add),
                    label: Text(l10n.newPlaylist),
                  ),
                if (_editablePlaylist)
                  PopupMenuButton<String>(
                    enabled: !_busy,
                    onSelected: _managePlaylist,
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'add',
                        child: Text(l10n.playlistAddSongs),
                      ),
                      if (widget.parent!.manualPlaylistOrder)
                        PopupMenuItem(
                          value: 'order',
                          child: Text(l10n.playlistOrder),
                        ),
                      PopupMenuItem(value: 'rename', child: Text(l10n.rename)),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(l10n.libraryDeletePlaylist),
                      ),
                    ],
                  ),
                BusyBar(busy: _busy || _loading),
                if (_kind == LinkCatalogKind.bands)
                  Expanded(
                    child: CustomScrollView(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        BandBrowser(
                          key: ObjectKey(widget.session),
                          session: widget.session,
                          controller: _scroll,
                          scope: l10n.computer,
                          query: _search.text.trim(),
                          onClear: () {
                            _search.clear();
                            _load();
                          },
                          onOpen: (row) {
                            if (_connected && row.peer != null) {
                              _open(row.peer!);
                            }
                          },
                        ),
                      ],
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount:
                          _rows.length +
                          1 +
                          (widget.parentKind == LinkCatalogParent.artist
                              ? 1
                              : 0),
                      itemBuilder: (context, index) {
                        if (widget.parentKind == LinkCatalogParent.artist) {
                          if (index == 0) {
                            return ArtistBands(
                              name: widget.parent!.title,
                              count: widget.parent!.count ?? 0,
                              includeLocal: false,
                            );
                          }
                          index--;
                        }
                        if (index == _rows.length) {
                          final query = _search.text.trim();
                          // 重试、空态与留白之间淡入淡出，高度一并过渡。
                          return Swap(
                            resize: true,
                            alignment: Alignment.topCenter,
                            child: _failed
                                ? TextButton(
                                    key: const ValueKey('retry'),
                                    onPressed: () => _load(_next ?? 1),
                                    child: Text(l10n.retry),
                                  )
                                : !_loading && _rows.isEmpty
                                ? query.isEmpty
                                      ? EchoEmptyState(
                                          key: const ValueKey('empty'),
                                          icon: Icons.inbox_outlined,
                                          title: l10n.emptyHereTitle,
                                        )
                                      : EchoEmptyState(
                                          key: ValueKey(('none', query)),
                                          icon: Icons.search_rounded,
                                          title: l10n.searchNoResultsTitle(
                                            query,
                                          ),
                                          detail: l10n.searchNoResultsDetail,
                                        )
                                : const SizedBox(
                                    key: ValueKey('end'),
                                    width: double.infinity,
                                  ),
                          );
                        }
                        final row = _rows[index];
                        final song = row.kind == 'track';
                        final title = _entryTitle(l10n, row);
                        final icon = switch (row.kind) {
                          'track' => Icons.music_note_outlined,
                          'folder' => Icons.folder_outlined,
                          _ => Icons.library_music_outlined,
                        };
                        final phonePlayable =
                            widget.phone != null && row.canPlay;
                        return _reveal.wrap(
                          index,
                          ListTile(
                            title: row.mqa
                                ? Row(
                                    children: [
                                      Flexible(child: Text(title)),
                                      const SizedBox(width: 8),
                                      const FormatBadge(
                                        AudioQuality.lossless('', mqa: true),
                                      ),
                                    ],
                                  )
                                : Text(title),
                            subtitle: row.subtitle.isEmpty
                                ? null
                                : Text(
                                    song || row.kind == 'album'
                                        ? l10n.pcArtist(row.subtitle)
                                        : row.subtitle,
                                  ),
                            leading: SizedBox.square(
                              dimension: 44,
                              child: row.coverId == null
                                  ? Icon(icon)
                                  : FutureBuilder<LinkThumbnail?>(
                                      key: ValueKey(row.coverId),
                                      future: widget.session.catalog.thumbnail(
                                        row.coverId!,
                                        size: 160,
                                      ),
                                      // 缩略图读到后从图标淡入。
                                      builder: (context, snapshot) => Swap(
                                        child: snapshot.data == null
                                            ? Icon(
                                                icon,
                                                key: const ValueKey('icon'),
                                              )
                                            : ClipRRect(
                                                key: const ValueKey('cover'),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                child: Image.memory(
                                                  snapshot.data!.bytes,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (_, _, _) =>
                                                      const Icon(
                                                        Icons
                                                            .music_note_outlined,
                                                      ),
                                                ),
                                              ),
                                      ),
                                    ),
                            ),
                            enabled:
                                !_busy &&
                                (widget.pickTrack ||
                                    !song ||
                                    phonePlayable ||
                                    _player),
                            onTap:
                                widget.pickTrack ||
                                    !song ||
                                    (widget.phone == null ||
                                            widget.remote.remoteMode
                                        ? _player
                                        : phonePlayable)
                                ? () => _open(row)
                                : null,
                            trailing: !song
                                ? const Icon(Icons.chevron_right)
                                : !widget.pickTrack &&
                                      (widget.phone != null ||
                                          (_editablePlaylist &&
                                              row.playlistItemId != null))
                                ? PopupMenuButton<String>(
                                    enabled: !_busy,
                                    onSelected: (action) {
                                      if (action == 'remove') {
                                        _removePlaylistItem(row);
                                      } else if (action == 'download') {
                                        _download(row);
                                      } else {
                                        _play(
                                          row,
                                          onPc: action == 'pc',
                                          selectOutput: true,
                                        );
                                      }
                                    },
                                    itemBuilder: (_) => [
                                      if (_editablePlaylist &&
                                          row.playlistItemId != null)
                                        PopupMenuItem(
                                          value: 'remove',
                                          child: Text(
                                            l10n.libraryRemoveFromPlaylist,
                                          ),
                                        ),
                                      if (phonePlayable)
                                        PopupMenuItem(
                                          value: 'phone',
                                          child: Text(l10n.linkPlayHere),
                                        ),
                                      if (_player)
                                        PopupMenuItem(
                                          value: 'pc',
                                          child: Text(l10n.linkPlayThere),
                                        ),
                                      if (_transfers && row.canDownload)
                                        PopupMenuItem(
                                          value: 'download',
                                          child: Text(l10n.linkDownloadTrack),
                                        ),
                                    ],
                                  )
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
