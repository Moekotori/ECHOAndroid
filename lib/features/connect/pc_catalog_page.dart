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
import 'pc_catalog_filters.dart';
import 'pc_catalog_navigation.dart';
import 'pc_catalog_playback.dart';
import 'pc_catalog_sort.dart';
import 'pc_playlist_order.dart';
import 'pc_playlist_picker.dart';
import 'playback_continuation.dart' show linkPlaybackSourceKey;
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
  Timer? _playlistRefresh;
  (String?, int)? _playlistVersion;
  bool _playlistDirty = false;
  bool _visible = false;
  LinkCatalogKind _kind = LinkCatalogKind.songs;
  final _sorts = <LinkCatalogKind, String?>{};
  final _unsupportedSorts = <String>{};
  String? get _sort {
    final code = _sorts[_kind] ?? pcDefaultSort(_kind, widget.parentKind);
    if (_unsupportedSorts.contains(code)) return null;
    return code == 'titleAsc' &&
            widget.parentKind != LinkCatalogParent.album &&
            widget.parentKind != LinkCatalogParent.playlist &&
            _kind != LinkCatalogKind.folders
        ? null
        : code;
  }

  bool _supportsSorting = false;
  bool _supportsBrowse = false, _supportsLocate = false;
  final _filters = <LinkCatalogKind, PcFilters>{};
  PcFilters get _scope => _filters[_kind] ?? PcFilters.empty;
  LinkCatalogKind get _wireKind =>
      _scope.likedAlbums ? LinkCatalogKind.likedAlbums : _kind;
  Map<String, dynamic>? _facts;
  int _start = 0;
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
  String? get _playingTrack {
    final phone = widget.phone?.nativeState;
    final device = widget.remote.connectedDevice;
    if (!widget.remote.remoteMode &&
        phone != null &&
        device != null &&
        phone.linkSourceKey == linkPlaybackSourceKey(widget.session, device)) {
      return phone.linkTrackId;
    }
    return widget.remote.connectedPlayback?.trackId;
  }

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
    _visible = TickerMode.valuesOf(context).enabled;
    _schedulePlaylistRefresh();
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
        _supportsSorting = _supportsBrowse = _supportsLocate = false;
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
    _playlistVersion = _currentPlaylistVersion;
    widget.remote.addListener(_watchPlaylists);
  }

  (String?, int)? get _currentPlaylistVersion {
    if (!_connected) return null;
    final now = widget.remote.connectedPlayback;
    final revision = now?.playlistRevision;
    return revision == null ? null : (now?.epoch, revision);
  }

  bool get _playlistView =>
      widget.parentKind == LinkCatalogParent.playlist ||
      _kind == LinkCatalogKind.playlists ||
      _kind == LinkCatalogKind.liked ||
      _scope.likedAlbums ||
      _scope.dependsOnPlaylists;

  // Both v1 polling and v2 SSE carry the same library revision. Keep one
  // cursor per page so a hidden parent catches up when it becomes visible.
  void _watchPlaylists() {
    if (!_connected) {
      // A pending page is discarded while offline. Re-read it even when
      // the same session reconnects without a playlist revision change.
      if (_playlistView && _loading) _playlistDirty = true;
      return;
    }
    final next = _currentPlaylistVersion;
    if (next != null) {
      final previous = _playlistVersion;
      _playlistVersion = next;
      if (_playlistView && previous != null && previous != next) {
        _playlistDirty = true;
      }
    }
    _schedulePlaylistRefresh();
  }

  void _schedulePlaylistRefresh() {
    if (!_playlistDirty ||
        !_visible ||
        _busy ||
        !_connected ||
        _playlistRefresh != null) {
      return;
    }
    _playlistRefresh = Timer(const Duration(milliseconds: 180), () {
      _playlistRefresh = null;
      if (_playlistDirty && _playlistView && _visible && !_busy && _connected) {
        unawaited(_load());
      }
    });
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
    if (page == 1) {
      _start = 0;
      _playlistRefresh?.cancel();
      _playlistRefresh = null;
      _playlistDirty = false;
    }
    _debounce?.cancel();
    _stopBrowse();
    if (_kind == LinkCatalogKind.bands) {
      _request++;
      setState(() {
        _rows.clear();
        _pages.clear();
        _next = null;
        _loading = _failed = _supportsSorting = _supportsBrowse =
            _supportsLocate = false;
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
        kind: _wireKind,
        filters: _scope.encoded,
        albumArtists: _scope.albumArtists,
        detailLocale:
            page == 1 &&
                (widget.parentKind == LinkCatalogParent.album ||
                    widget.parentKind == LinkCatalogParent.artist)
            ? Localizations.localeOf(context).toLanguageTag()
            : null,
        page: page,
        query: _search.text.trim(),
        sort: _sort,
        parentKind: widget.parentKind,
        parentId: widget.parent?.id,
        abort: abort.future,
      );
      if (!mounted || request != _request || !_connected) return;
      setState(() {
        _reveal.mark(_rows.length);
        _pages.add(result);
        _rows.addAll(result.entries);
        if (page == 1) _facts = result.facts;
        _supportsSorting = result.supportsSorting;
        _supportsBrowse = result.supportsBrowse;
        _supportsLocate = result.supportsLocate;
        _next =
            result.hasNext && result.entries.isNotEmpty && result.page == page
            ? page + 1
            : null;
      });
    } on Exception catch (error) {
      if (!mounted || request != _request || !_connected) return;
      // Older peers reject e.g. albumOrder. Only retry the first read and
      // retain the actual fallback order for paging and playback.
      if (page == 1 &&
          _sort != null &&
          error is LinkException &&
          (error.code == 'invalid_peer_catalog_sort' ||
              error.code == 'unsupported_peer_catalog_sort')) {
        _unsupportedSorts.add(_sort!);
        _sorts[_kind] = 'titleAsc';
        if (_deviceId != null) _memory?.write(_sortKey(_kind), _sorts[_kind]);
        return _load();
      }
      setState(() => _failed = true);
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

  Future<void> _filter() async {
    final target = widget.remote.sessionKey;
    final kind = _kind;
    final value = await showPcFilters(
      context,
      widget.session.catalog,
      kind,
      _scope,
      _facts,
    );
    if (!mounted ||
        !_connected ||
        target != widget.remote.sessionKey ||
        value == null ||
        _kind != kind) {
      return;
    }
    _filters[kind] = value;
    _position.reset();
    await _load();
  }

  // A lookup returns a zero-based index, not a page. Fetch just that window
  // and keep full page entries for queue anchors and reverse navigation.
  Future<void> _jump(PcLookup lookup) => _run((cancel) async {
    if (_pages.isEmpty || _loading) return;
    final target = widget.remote.sessionKey;
    final request = _request;
    bool current() =>
        _connected &&
        (lookup.trackId == null || lookup.trackId == _playingTrack) &&
        target == widget.remote.sessionKey &&
        request == _request;
    final size = _pages.first.pageSize;
    if (size <= 0) return;
    final index =
        lookup.offset ??
        await widget.session.catalog.locate(
          kind: _wireKind,
          query: _search.text.trim(),
          sort: _sort,
          filters: _scope.encoded,
          albumArtists: _scope.albumArtists,
          initial: lookup.initial,
          random: lookup.random,
          trackId: lookup.trackId,
          abort: cancel,
        );
    if (!mounted || !current()) return;
    if (index == null) {
      showEchoToast(context, context.l10n.pcLocationMissing);
      return;
    }
    final number = index ~/ size + 1;
    final page = await widget.session.catalog.browse(
      kind: _wireKind,
      query: _search.text.trim(),
      sort: _sort,
      filters: _scope.encoded,
      albumArtists: _scope.albumArtists,
      page: number,
      abort: cancel,
    );
    if (!mounted || !current()) return;
    final entry = page.entries.elementAtOrNull(index % size);
    if (page.page != number ||
        page.pageSize != size ||
        entry == null ||
        (_kind == LinkCatalogKind.songs &&
            !lookup.random &&
            lookup.trackId != null &&
            entry.id != lookup.trackId)) {
      showEchoToast(context, context.l10n.pcLocationMissing);
      return;
    }
    setState(() {
      _start = index;
      _failed = false;
      _pages
        ..clear()
        ..add(page);
      _rows
        ..clear()
        ..addAll(page.entries.skip(index % size));
      _next = page.hasNext ? number + 1 : null;
      _reveal.mark(0);
    });
    _position.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadNextIfNearEnd());
  });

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

  Future<void> _queueTrack(LinkCatalogEntry track, {required bool next}) =>
      _run((_) async {
        final target = widget.remote.sessionKey;
        await widget.session.queueTrack(track.id, next: next);
        if (!mounted || !_connected || target != widget.remote.sessionKey) {
          return;
        }
        widget.remote.refresh();
        showEchoToast(
          context,
          next ? context.l10n.willPlayNext : context.l10n.addedToQueue,
        );
      });

  Future<void> _play(
    LinkCatalogEntry entry, {
    required bool onPc,
    bool selectOutput = false,
  }) => _run((cancel) async {
    final page = _pages.firstWhere((p) => p.entries.contains(entry));
    final session = widget.session;
    final target = widget.remote.sessionKey;
    bool current() =>
        mounted &&
        _connected &&
        target == widget.remote.sessionKey &&
        identical(widget.session, session) &&
        _pages.contains(page);
    await PcCatalogPlayback(
      kind: _kind,
      filters: _scope.encoded,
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
    final target = widget.remote.sessionKey;
    final cancel = _cancel = Completer<void>();
    setState(() => _busy = true);
    try {
      await action(cancel.future);
    } on Exception catch (error) {
      if (mounted &&
          !cancel.isCompleted &&
          target == widget.remote.sessionKey) {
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
      if (mounted) {
        setState(() => _busy = false);
        _schedulePlaylistRefresh();
      }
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
    widget.remote.removeListener(_watchPlaylists);
    _playlistRefresh?.cancel();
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
      '$_memoryKey/${_kind.name}/${Uri.encodeComponent(query)}${_scope.count > 0 || _start != 0 ? '/temporary/$_start/${identityHashCode(_scope)}' : ''}',
      ready: !_loading && !_failed,
      persist:
          _deviceId != null &&
          query.isEmpty &&
          _scope.count == 0 &&
          _start == 0,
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
                      prefixIcon:
                          _supportsBrowse &&
                              const {
                                LinkCatalogKind.songs,
                                LinkCatalogKind.albums,
                                LinkCatalogKind.artists,
                                LinkCatalogKind.liked,
                              }.contains(_kind)
                          ? IconButton(
                              tooltip: l10n.filters,
                              onPressed: _busy ? null : _filter,
                              icon: Badge.count(
                                count: _scope.count,
                                isLabelVisible: _scope.count > 0,
                                child: const Icon(Icons.tune),
                              ),
                            )
                          : const Icon(Icons.search),
                      counterText: '',
                      suffixIcon: _supportsSorting
                          ? PopupMenuButton<String>(
                              icon: const Icon(Icons.sort_rounded),
                              tooltip: l10n.sort,
                              initialValue: _sort ?? 'titleAsc',
                              onSelected: (sort) {
                                _sorts[_kind] = sort;
                                if (_deviceId != null) {
                                  _memory?.write(_sortKey(_kind), sort);
                                }
                                _position.reset();
                                _debounce?.cancel();
                                _load();
                              },
                              itemBuilder: (_) {
                                final choices = pcSortChoices(
                                  l10n,
                                  _kind,
                                  widget.parentKind,
                                );
                                return [
                                  for (final choice in choices.entries)
                                    if (!_unsupportedSorts.contains(choice.key))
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
                                _supportsSorting = _supportsBrowse =
                                    _supportsLocate = false;
                                _debounce?.cancel();
                                _load();
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_supportsLocate &&
                    widget.parentKind == null &&
                    _pages.isNotEmpty &&
                    const {
                      LinkCatalogKind.songs,
                      LinkCatalogKind.albums,
                      LinkCatalogKind.artists,
                    }.contains(_wireKind))
                  ListenableBuilder(
                    listenable: widget.phone ?? widget.remote,
                    builder: (_, _) => PcCatalogNavigation(
                      kind: _kind,
                      trackId: _playingTrack,
                      enabled: !_loading && !_busy,
                      start: _start,
                      size: _pages.first.pageSize,
                      total: _pages.first.total,
                      onJump: _jump,
                      showLetters: (_sort ?? 'titleAsc') == 'titleAsc',
                    ),
                  ),
                if (_scope.encoded != null &&
                    _player &&
                    widget
                            .session
                            .currentDevice
                            ?.capabilities['catalogPlaybackFilters'] !=
                        true &&
                    (widget.phone == null || widget.remote.remoteMode))
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      l10n.pcFilteredQueueLimit,
                      style: Theme.of(context).textTheme.bodySmall,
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
                          (_facts == null ? 0 : 1) +
                          (widget.parentKind == LinkCatalogParent.artist
                              ? 1
                              : 0),
                      itemBuilder: (context, index) {
                        if (_facts case final facts?) {
                          if (index == 0) return PcCatalogFacts(facts);
                          index--;
                        }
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
                        final target = widget.remote.sessionKey;
                        final canQueue =
                            row.canPlay &&
                            widget.remote.connectedDevice?.canQueueTrack ==
                                true;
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
                                  : _CatalogCover(
                                      catalog: widget.session.catalog,
                                      coverId: row.coverId!,
                                      songId: song ? row.id : null,
                                      icon: icon,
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
                                          canQueue ||
                                          (_editablePlaylist &&
                                              row.playlistItemId != null))
                                ? PopupMenuButton<String>(
                                    enabled: !_busy,
                                    onSelected: (action) {
                                      if (!mounted ||
                                          target != widget.remote.sessionKey ||
                                          !_rows.contains(row)) {
                                        return;
                                      }
                                      if (action == 'next' ||
                                          action == 'append') {
                                        _queueTrack(
                                          row,
                                          next: action == 'next',
                                        );
                                      } else if (action == 'remove') {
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
                                      if (canQueue) ...[
                                        PopupMenuItem(
                                          value: 'next',
                                          child: Text(l10n.pcQueueNext),
                                        ),
                                        PopupMenuItem(
                                          value: 'append',
                                          child: Text(l10n.pcQueueAppend),
                                        ),
                                      ],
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

class _CatalogCover extends StatefulWidget {
  _CatalogCover({
    required this.catalog,
    required this.coverId,
    required this.songId,
    required this.icon,
  }) : super(key: ValueKey((catalog, coverId, songId)));

  final LinkCatalog catalog;
  final String coverId;
  final String? songId;
  final IconData icon;

  @override
  State<_CatalogCover> createState() => _CatalogCoverState();
}

class _CatalogCoverState extends State<_CatalogCover> {
  Completer<void>? _abort;
  Future<LinkThumbnail?>? _image;
  bool _deferred = false;

  @override
  void dispose() {
    _abort?.complete();
    super.dispose();
  }

  void _afterScroll(Duration _) {
    if (!mounted) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance.addPostFrameCallback(_afterScroll);
      return;
    }
    setState(() => _deferred = false);
  }

  @override
  Widget build(BuildContext context) {
    final active = TickerMode.valuesOf(context).enabled;
    if (!active) {
      _abort?.complete();
      _abort = null;
      _image = null;
    } else if (_image == null && !_deferred) {
      if (Scrollable.recommendDeferredLoadingForContext(context)) {
        _deferred = true;
        WidgetsBinding.instance.addPostFrameCallback(_afterScroll);
      } else {
        final abort = _abort = Completer<void>();
        _image = widget.catalog.thumbnail(
          widget.coverId,
          songId: widget.songId,
          abort: abort.future,
        );
      }
    }
    return FutureBuilder<LinkThumbnail?>(
      future: _image,
      builder: (context, snapshot) => Swap(
        child: snapshot.data == null
            ? Icon(widget.icon, key: const ValueKey('icon'))
            : ClipRRect(
                key: const ValueKey('cover'),
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  snapshot.data!.bytes,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Icon(widget.icon),
                ),
              ),
      ),
    );
  }
}
