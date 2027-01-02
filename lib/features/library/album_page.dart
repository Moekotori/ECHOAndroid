import 'dart:async';
import 'dart:math' as math;

import '../../design/page_activity.dart';
import '../../design/remembered_scroll.dart';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/detail.dart';
import '../../design/spring_chime/jacket.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_tint.dart';
import '../../design/eq_bars.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../design/toast.dart';
import '../connect/connected_device.dart';
import '../home/section_header.dart';
import '../player/player_controller.dart';
import 'album_tile.dart';
import 'collection_shortcut.dart';
import 'nfc_music_host.dart';
import 'artist_page.dart';
import 'format_badge.dart';
import 'collection_heading.dart';
import 'folder_heading.dart' show ActionDivider;
import 'catalog_playlist_actions.dart';
import 'track.dart';
import 'track_search_page.dart';
import 'device_album_catalog.dart';
import 'device_song_window.dart';
import 'device_track.dart';
import 'device_playlist_actions.dart' show localCollectionChanges;
import 'device_library_page.dart';
import 'package:echo_platform/echo_platform.dart';
import 'track_menu.dart';
import 'album_actions.dart';
import '../connect/pc_playback_route.dart';
import '../../l10n/localization.dart';
import '../../design/page_surface.dart';

/// 在当前标签的导航栈里推入专辑页。[heroTag] 与来源封面一致时，封面会飞入大图。
void openAlbum(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySource source,
  required Album album,
  Object? heroTag,
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      settings: source.kind != SourceKind.device
          ? null
          : RouteSettings(
              name: 'memory/album',
              arguments: {
                'source': source.id,
                'id': album.id,
                'title': album.title,
                'artist': album.artist,
                'year': album.year,
                'lead': album.lead.id,
                'cover': album.lead.cover.localTrackId,
                'codec': album.lead.quality.codec,
              },
            ),
      builder: (_) => AlbumPage(
        catalog: catalog,
        source: source,
        album: album,
        heroTag: heroTag,
      ),
    ),
  );
}

Route<void>? restoreAlbumRoute(
  LibraryCatalog? catalog,
  RouteSettings settings,
) {
  if (catalog == null) return null;
  if (settings case RouteSettings(
    name: 'memory/album',
    arguments: {
      'source': final String sourceId,
      'id': final String? id,
      'title': final String title,
      'artist': final String artist,
      'year': final int? year,
      'lead': final String lead,
      'cover': final String? cover,
      'codec': final String codec,
    },
  )) {
    final source = catalog.sources
        .where((source) => source.id == sourceId)
        .firstOrNull;
    if (source == null || source.kind != SourceKind.device) return null;
    final album = catalog is DeviceAlbumCatalog
        ? Album(
            id: id,
            title: title,
            artist: artist,
            year: year,
            lead: Track(
              id: lead,
              title: title,
              artist: artist,
              album: title,
              duration: Duration.zero,
              quality: AudioQuality.lossless(codec),
              cover: CoverArt(lead.hashCode, localTrackId: cover),
              indexKey: '#',
            ),
          )
        : albumsOf(catalog.tracksOf(source))
              .where((album) => album.title == title && album.artist == artist)
              .firstOrNull;
    if (album != null) {
      return CupertinoPageRoute<void>(
        settings: settings,
        builder: (_) =>
            AlbumPage(catalog: catalog, source: source, album: album),
      );
    }
  }
  return null;
}

/// 专辑页：大封面、标题与规格、播放/随机、按音轨号排列的曲目，以及同艺人的其他专辑。
///
/// 界面本身保持中性灰阶；只有正在播放的曲目行染封面色。
class AlbumPage extends StatefulWidget {
  const AlbumPage({
    super.key,
    required this.catalog,
    required this.source,
    required this.album,
    this.heroTag,
  });

  final LibraryCatalog catalog;
  final LibrarySource source;
  final Album album;
  final Object? heroTag;

  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> with PageActivity {
  static const _bar = 52.0;

  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  final _frost = FrostController();
  final _offset = ValueNotifier<double>(0);
  late var _tracks = widget.catalog.albumTracks(widget.source, widget.album);
  late var _more = albumsOf(
    widget.catalog.tracksOf(widget.source),
  ).where((a) => a.artist == widget.album.artist && a != widget.album).toList();
  final _window = DeviceSongWindow();
  final _pendingPages = <int>{};
  final _failedPages = <int>{};
  int? _albumCount;
  Duration? _albumDuration;
  int get _count => _albumCount ?? _tracks.length;
  Duration get _total =>
      _albumDuration ?? _tracks.fold(Duration.zero, (s, t) => s + t.duration);
  int? get _firstCursor => _tracks.length < _count ? _tracks.length : null;

  bool _contains(Track? track) =>
      track != null &&
      (_tracks.contains(track) ||
          (_albumCount != null &&
              (track.albumId == _album.id || _window.indexOf(track) >= 0)));
  late Album _album = widget.album;
  bool _favorite = false;
  bool _favoriteLoaded = false;
  bool _savingFavorite = false;
  bool _loadedTracks = false;
  int _loadRequest = 0;
  bool _refreshPending = true;
  bool _reading = false;
  bool _loadingDetails = false;

  Future<void> _toggleFavorite() async {
    if (widget.catalog is! DeviceAlbumCatalog) {
      setState(() => _favorite = !_favorite);
      return;
    }
    final albumId = _album.id;
    if (_savingFavorite || !_favoriteLoaded || albumId == null) return;
    final favorite = !_favorite;
    setState(() => _savingFavorite = true);
    try {
      await const LocalCollections().setAlbumFavorite(albumId, favorite);
      localCollectionChanges.value++;
      if (mounted) setState(() => _favorite = favorite);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _savingFavorite = false);
    }
  }

  bool get _browsable =>
      widget.catalog is DeviceAlbumCatalog ||
      widget.catalog is! AsyncAlbumCatalog;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      _offset.value = _scroll.offset;
      _frost.update(_scroll.offset);
    });
    if (widget.catalog is DeviceAlbumCatalog) {
      localCollectionChanges.addListener(_reload);
    }
  }

  @override
  void onPageActivityChanged(bool active) {
    if (active && _refreshPending) _reload();
    if (!active) {
      _loadRequest++;
      if (_pendingPages.isNotEmpty) _refreshPending = true;
      _pendingPages.clear();
      if (_reading || _loadingDetails) _refreshPending = true;
      _loadingDetails = false;
    }
  }

  void _reload() {
    if (!pageActive || _reading) {
      _refreshPending = true;
      return;
    }
    _refreshPending = false;
    if (widget.catalog case final AsyncAlbumCatalog catalog) {
      _reading = true;
      unawaited(
        _load(catalog).whenComplete(() {
          _reading = false;
          if (mounted && pageActive && _refreshPending) _reload();
        }),
      );
    }
  }

  Future<void> _load(AsyncAlbumCatalog catalog) async {
    final request = ++_loadRequest;
    try {
      if (catalog is DeviceAlbumCatalog) {
        final resolved = await catalog.resolve(_album);
        if (!mounted || request != _loadRequest) return;
        if (resolved == null) {
          showEchoToast(context, context.l10n.libraryActionFailed);
          return;
        }
        _album = resolved;
      }
      final LocalAlbumTrackPages? library = switch (catalog) {
        DeviceAlbumCatalog(library: final LocalAlbumTrackPages source) =>
          source,
        _ => null,
      };
      final first = library != null && _album.id != null
          ? await library.albumTrackPage(
              _album.id!,
              offset: 0,
              limit: DeviceSongWindow.maxRequest,
            )
          : null;
      final loaded = first == null
          ? await catalog.loadAlbumTracks(widget.source, _album)
          : first.page.tracks.map(displayDeviceTrack).toList(growable: false);
      if (!mounted || request != _loadRequest) return;
      setState(() {
        _loadedTracks = true;
        _tracks = loaded;
        _albumCount = first?.page.totalCount;
        _albumDuration = first?.duration;
        _window.clear();
        _pendingPages.clear();
        _failedPages.clear();
        if (first != null) _window.put(0, first.page);
      });
      if (!_refreshPending) {
        _loadingDetails = true;
        unawaited(_loadDetails(catalog, request));
      }
    } on Exception {
      if (mounted && request == _loadRequest) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  // Visible rows request just their window, including after jumping straight to the end.
  Widget _missingRow(int index) {
    const size = DeviceSongWindow.maxRequest;
    final offset = index ~/ size * size;
    final failed = _failedPages.contains(offset);
    if (!failed &&
        pageActive &&
        _pendingPages.length < 2 &&
        _pendingPages.add(offset)) {
      final request = _loadRequest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !pageActive || request != _loadRequest) return;
        unawaited(_loadPage(offset, request));
      });
    }
    return const SizedBox(height: 56);
  }

  Future<void> _loadPage(int offset, int request) async {
    final library =
        (widget.catalog as DeviceAlbumCatalog).library as LocalAlbumTrackPages;
    try {
      final result = await library.albumTrackPage(
        _album.id!,
        offset: offset,
        limit: DeviceSongWindow.maxRequest,
      );
      if (!mounted || !pageActive || request != _loadRequest) return;
      if (result.page.totalCount != _albumCount ||
          result.duration != _albumDuration) {
        _reload();
        return;
      }
      setState(() {
        if (result.page.tracks.isEmpty) {
          _failedPages.add(offset);
        } else {
          _window.put(offset, result.page);
        }
      });
    } on Exception {
      if (mounted && request == _loadRequest) {
        setState(() => _failedPages.add(offset));
      }
    } finally {
      if (request == _loadRequest) _pendingPages.remove(offset);
    }
  }

  void _playRow(Track track, int index) {
    if (_albumCount == null) {
      playFromLibrary(
        context,
        widget.source.kind,
        track,
        _tracks,
        startIndex: index,
        albumQueue: true,
      );
      return;
    }
    final window = _window.queueAt(index);
    if (window.tracks.isEmpty) return;
    playFromLibrary(
      context,
      widget.source.kind,
      track,
      window.tracks,
      startIndex: window.selected,
      albumQueue: true,
      albumId: _album.id,
      albumCursor: window.cursor < _count ? window.cursor : null,
    );
  }

  // 收藏和推荐都是附加信息，不能让较慢的读取挡住标签、曲目的更新。
  Future<void> _loadDetails(AsyncAlbumCatalog catalog, int request) async {
    bool current() => mounted && request == _loadRequest && pageActive;
    Future<void> favorite(String id) async {
      try {
        final value = await const LocalCollections().isAlbumFavorite(id);
        if (!current() || _savingFavorite) return;
        setState(() {
          _favoriteLoaded = value != null;
          _favorite = value == true;
        });
      } on Exception {
        // 旧宿主没有独立的专辑收藏状态。
      }
    }

    Future<void> shelf() async {
      try {
        final loaded = await catalog.loadMoreAlbums(widget.source, _album);
        if (current()) setState(() => _more = loaded);
      } on Exception {
        // 没有推荐时仍可浏览和播放专辑。
      }
    }

    await Future.wait([
      if (_album.id case final String id when catalog is DeviceAlbumCatalog)
        favorite(id),
      shelf(),
    ]);
    if (current()) _loadingDetails = false;
  }

  @override
  void dispose() {
    if (widget.catalog is DeviceAlbumCatalog) {
      localCollectionChanges.removeListener(_reload);
    }
    _position.dispose();
    _frost.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.source.kind != SourceKind.pc ||
        ConnectedDevice.of(context).sample) {
      return;
    }
    final route = ModalRoute.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          route != null &&
          route.isActive &&
          !ConnectedDevice.of(context).sample) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  void _play(PlayerController player) {
    final pc = playsOnPc(context, widget.source.kind);
    if (!pc && _contains(player.track)) {
      player.toggle();
    } else if (_tracks.isNotEmpty) {
      playFromLibrary(
        context,
        widget.source.kind,
        _tracks.first,
        _tracks,
        albumQueue: true,
        albumId: _album.id,
        albumCursor: _firstCursor,
      );
    }
  }

  void _shuffle(PlayerController player) {
    if (_tracks.isEmpty) return;
    final queue = [..._tracks]..shuffle();
    playFromLibrary(
      context,
      widget.source.kind,
      queue.first,
      queue,
      albumQueue: true,
      albumId: _album.id,
      albumCursor: _firstCursor,
      shuffled: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final id =
        widget.album.id ?? '${widget.album.artist}/${widget.album.title}';
    _position.restore(
      context,
      'album/${Uri.encodeComponent(widget.source.id)}/${Uri.encodeComponent(id)}',
      ready: _loadedTracks || widget.catalog is! AsyncAlbumCatalog,
    );
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final landscape = useLandscapeLayout(context, minWidth: 520);
    final cover = landscape
        ? collectionArtworkSize(context)
        : math.min(width - 120, 280.0);
    final player = PlayerScope.of(context);
    final album = _album;
    final quality = album.lead.quality;

    final lead = CollectionHeading.leading(context);
    final actions = <Widget>[
      _PlayButton(
        player: player,
        inAlbum: _contains(player.track),
        onTap: () => _play(player),
      ),
      const ActionDivider(),
      _ActionButton(
        icon: Icons.shuffle_rounded,
        label: context.l10n.shuffleShort,
        onTap: () => _shuffle(player),
      ),
      if (widget.catalog is DeviceAlbumCatalog)
        IconButton(
          tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
          icon: const Icon(Icons.more_horiz),
          onPressed: () => showAlbumActions(
            context,
            album: album,
            catalog: widget.catalog,
            source: widget.source,
          ),
        ),
    ];
    return PageSurface(
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: pad.top + _bar + 6)),
              SliverToBoxAdapter(
                child: CollectionHeading(
                  landscape: landscape,
                  actions: lead
                      ? Row(mainAxisSize: MainAxisSize.min, children: actions)
                      : null,
                  artwork: _Cover(
                    art: album.lead.cover,
                    size: cover,
                    heroTag: widget.heroTag,
                    offset: _offset,
                  ),
                  summary: StaggerIn(
                    order: 2,
                    child: _Heading(
                      album: album,
                      count: _count,
                      total: _total,
                      onArtist: _browsable
                          ? () => openArtistNamed(
                              context,
                              catalog: widget.catalog,
                              source: widget.source,
                              name: album.artist,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
              if (!lead)
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: actions,
                      ),
                    ),
                  ),
                ),
              SliverList.builder(
                itemCount: _count,
                itemBuilder: (context, i) {
                  final t = _albumCount == null ? _tracks[i] : _window[i];
                  if (t == null) return _missingRow(i);
                  return StaggerIn(
                    order: 4 + math.min(i, 8),
                    child: _AlbumTrackRow(
                      number: t.trackNumber ?? i + 1,
                      track: t,
                      showArtist: t.artist != album.artist,
                      showQuality: t.quality.badge != quality.badge,
                      divider: i < _count - 1,
                      isCurrent: player.track == t,
                      playing: player.playing,
                      onTap: () =>
                          player.track == t &&
                              (_albumCount != null ||
                                  _tracks.indexOf(t) ==
                                      _tracks.lastIndexOf(t)) &&
                              !playsOnPc(context, widget.source.kind)
                          ? player.toggle()
                          : _playRow(t, i),
                      onMore: () => showTrackMenu(
                        context,
                        track: t,
                        source: widget.source,
                        catalog: _browsable ? widget.catalog : null,
                        onPlaylist: catalogPlaylistAdder(
                          context,
                          catalog: widget.catalog,
                          source: widget.source,
                          track: t,
                        ),
                        inAlbum: true,
                      ),
                    ),
                  );
                },
              ),
              SliverToBoxAdapter(child: _Footer(source: widget.source)),
              if (_more.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: SectionHeader(
                    title: context.l10n.moreAlbumsBy(album.artist),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _MoreShelf(
                    onHold: (a) => showAlbumActions(
                      context,
                      catalog: widget.catalog,
                      source: widget.source,
                      album: a,
                    ),
                    albums: _more,
                    onOpen: (a, tag) => openAlbum(
                      context,
                      catalog: widget.catalog,
                      source: widget.source,
                      album: a,
                      heroTag: tag,
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 12)),
            ],
          ),
          if (_failedPages.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: pad.bottom + 12,
              child: Center(
                child: FilledButton.tonalIcon(
                  onPressed: () => setState(_failedPages.clear),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(context.l10n.retry),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: FrostedBar(
              frost: _frost,
              child: Padding(
                padding: EdgeInsets.only(top: pad.top),
                child: SizedBox(
                  height: _bar,
                  child: Row(
                    children: [
                      const SizedBox(width: 4),
                      EchoIconButton(
                        icon: Icons.chevron_left_rounded,
                        iconSize: 32,
                        label: context.l10n.back,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      Expanded(
                        child: ValueListenableBuilder<double>(
                          valueListenable: _offset,
                          builder: (context, y, child) => Opacity(
                            opacity: ((y - cover - 18) / 26).clamp(0.0, 1.0),
                            child: child,
                          ),
                          child: Text(
                            album.title,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -.2,
                              color: c.fg,
                            ),
                          ),
                        ),
                      ),
                      if (AppUpdates.isAndroid &&
                          widget.catalog is DeviceAlbumCatalog &&
                          album.id != null)
                        EchoIconButton(
                          icon: Icons.add_to_home_screen_rounded,
                          label: context.l10n.pinPlaybackShortcut,
                          onTap: () => pinCollectionPlayback(
                            context,
                            LocalCollectionParent.album,
                            album.id!,
                            album.title,
                          ),
                        ),
                      if (widget.catalog is DeviceAlbumCatalog &&
                          album.id != null &&
                          NfcMusicHost.of(context) != null)
                        EchoIconButton(
                          icon: Icons.nfc_rounded,
                          label: context.l10n.nfcWrite,
                          onTap: () => NfcMusicHost.write(
                            context,
                            'album',
                            album.id!,
                            album.title,
                          ),
                        ),
                      _FavoriteButton(
                        on: _favorite,
                        onTap:
                            _savingFavorite ||
                                (widget.catalog is DeviceAlbumCatalog &&
                                    (!_favoriteLoaded ||
                                        !_loadedTracks ||
                                        _tracks.isEmpty))
                            ? null
                            : _toggleFavorite,
                      ),
                      EchoIconButton(
                        icon: Icons.search_rounded,
                        label: context.l10n.searchLibrary,
                        onTap: () {
                          if (widget.catalog
                              case final DeviceAlbumCatalog catalog
                              when album.id != null) {
                            Navigator.push(
                              context,
                              searchRoute(
                                (_) => Scaffold(
                                  body: DeviceLibraryPage(
                                    library: catalog.library,
                                    focusSearch: true,
                                    parent: LocalCollectionParent.album,
                                    entry: LocalCollectionEntry.fromMap({
                                      'id': album.id!,
                                      'title': album.title,
                                      'subtitle': album.artist,
                                      'count': _count,
                                    }),
                                  ),
                                ),
                              ),
                            );
                          } else {
                            openTrackSearch(
                              context,
                              album.title,
                              _tracks,
                              widget.source,
                            );
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 大封面。上滑时略微缩小并淡出，下拉越界时轻微放大。
class _Cover extends StatelessWidget {
  const _Cover({
    required this.art,
    required this.size,
    required this.heroTag,
    required this.offset,
  });

  final CoverArt art;
  final double size;
  final Object? heroTag;
  final ValueNotifier<double> offset;

  @override
  Widget build(BuildContext context) {
    final framed = EchoColors.of(context).springChime;
    Widget image = framed
        ? SpringJacket(
            frame: SpringFrame.detail,
            child: CoverImage(art, radius: 7, border: false),
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x52000000),
                  blurRadius: 40,
                  spreadRadius: -14,
                  offset: Offset(0, 22),
                ),
              ],
            ),
            child: CoverImage(art, radius: 16),
          );
    if (heroTag != null) image = Hero(tag: heroTag!, child: image);
    return SpringDetail(
      size: size,
      artwork: ValueListenableBuilder<double>(
        valueListenable: offset,
        child: image,
        builder: (context, y, child) {
          final scale = y < 0
              ? 1 + math.min(-y, 160) / 700
              : 1 - (y / size).clamp(0.0, 1.0) * .1;
          final fade = 1 - (y / (size * 1.1)).clamp(0.0, 1.0) * .7;
          return Opacity(
            opacity: fade,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          );
        },
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({
    required this.album,
    required this.count,
    required this.total,
    this.onArtist,
  });

  final Album album;
  final int count;
  final Duration total;
  final VoidCallback? onArtist;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final meta = [
      if (album.year != null) '${album.year}',
      context.l10n.trackCount(count),
      formatSpan(total, context.l10n),
    ].join(' · ');
    final lead = CollectionHeading.leading(context);
    return Padding(
      padding: lead
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(28, 24, 28, 0),
      child: Column(
        crossAxisAlignment: lead
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(
            album.title,
            textAlign: lead ? TextAlign.start : TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: lead ? 34 : 23,
              fontWeight: FontWeight.w700,
              letterSpacing: lead ? -.9 : -.5,
              height: 1.2,
              color: c.fg,
            ),
          ),
          SizedBox(height: lead ? 8 : 6),
          Pressable(
            scale: .95,
            onTap: onArtist,
            semanticLabel: context.l10n.artistSemantics(album.artist),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: lead ? 0 : 8,
                vertical: 2,
              ),
              child: Text(
                album.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: c.fg2,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: lead ? WrapAlignment.start : WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              FormatBadge(album.lead.quality),
              Text(
                meta,
                style: TextStyle(
                  fontSize: 12.5,
                  color: c.fg3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 播放。专辑内的歌正在播放时变为暂停/继续。
class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.player,
    required this.inAlbum,
    required this.onTap,
  });

  final PlayerController player;
  final bool inAlbum;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = !inAlbum
        ? (Icons.play_arrow_rounded, context.l10n.play)
        : player.playing
        ? (Icons.pause_rounded, context.l10n.pause)
        : (Icons.play_arrow_rounded, context.l10n.resume);
    return _ActionButton(icon: icon, label: label, primary: true, onTap: onTap);
  }
}

/// 简介下的文字动作：无底色，主操作用正文色，次操作淡一级。点曲目行同样能播，这两个不抢位置。
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final tone = primary ? c.fg : c.fg2;
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: SizedBox(
        height: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: AnimatedSwitcher(
            duration: Motion.of(context, Motion.fast),
            child: Row(
              key: ValueKey(label),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: primary ? 22 : 18, color: tone),
                SizedBox(width: primary ? 4 : 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: .2,
                    color: tone,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FavoriteButton extends StatelessWidget {
  const _FavoriteButton({required this.on, required this.onTap});
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .82,
      onTap: onTap,
      semanticLabel: on
          ? context.l10n.unfavoriteAlbum
          : context.l10n.favoriteAlbum,
      child: SizedBox.square(
        dimension: 40,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          switchInCurve: Motion.spring,
          transitionBuilder: (child, a) => ScaleTransition(
            scale: Tween(begin: .6, end: 1.0).animate(a),
            child: FadeTransition(opacity: a, child: child),
          ),
          child: Icon(
            on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            key: ValueKey(on),
            size: 22,
            color: on ? c.liked : c.fg,
          ),
        ),
      ),
    );
  }
}

/// 专辑内曲目行：音轨号代替封面。正在播放时音轨号换成跳动竖条，标题染封面色。
class _AlbumTrackRow extends StatelessWidget {
  const _AlbumTrackRow({
    required this.number,
    required this.track,
    required this.showArtist,
    required this.showQuality,
    required this.divider,
    required this.isCurrent,
    required this.playing,
    required this.onTap,
    required this.onMore,
  });

  final int number;
  final Track track;
  final bool showArtist, showQuality, divider, isCurrent, playing;
  final VoidCallback onTap, onMore;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final tint = c.tintInk(CoverTint.of(context));
    return Pressable(
      scale: .985,
      onTap: onTap,
      semanticLabel: context.l10n.playNamedItem(track.title),
      child: SizedBox(
        height: 56,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
              child: Row(
                children: [
                  SizedBox(
                    width: 26,
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, Motion.medium),
                      child: isCurrent
                          ? Align(
                              key: const ValueKey('eq'),
                              alignment: Alignment.centerLeft,
                              child: EqBars(
                                playing: playing,
                                color: tint,
                                size: const Size(13, 15),
                              ),
                            )
                          : Text(
                              '$number',
                              key: const ValueKey('n'),
                              style: TextStyle(
                                fontSize: 14,
                                color: c.fg3,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: Motion.of(context, Motion.medium),
                          style: TextStyle(
                            fontFamily: DefaultTextStyle.of(
                              context,
                            ).style.fontFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            color: isCurrent ? tint : c.fg,
                          ),
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (showArtist || showQuality) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              if (showQuality) ...[
                                FormatBadge(track.quality),
                                const SizedBox(width: 6),
                              ],
                              if (showArtist)
                                Expanded(
                                  child: Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.fg2,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (track.favorite)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.favorite_rounded,
                        size: 13,
                        color: c.fg3,
                      ),
                    ),
                  const SizedBox(width: 10),
                  Text(
                    formatDuration(track.duration),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: c.fg3,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  EchoIconButton(
                    icon: Icons.more_vert_rounded,
                    label: context.l10n.moreActions,
                    onTap: onMore,
                    size: 34,
                    iconSize: 19,
                    color: c.fg3,
                  ),
                ],
              ),
            ),
            if (divider)
              Positioned(
                left: 52,
                right: 16,
                bottom: 0,
                child: Container(height: .5, color: c.line),
              ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.source});
  final LibrarySource source;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pc = source.kind == SourceKind.pc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Row(
        children: [
          Icon(
            pc ? Icons.desktop_windows_rounded : Icons.smartphone_rounded,
            size: 14,
            color: c.fg3,
          ),
          const SizedBox(width: 6),
          Text(
            pc
                ? context.l10n.streamingFrom(source.name)
                : context.l10n.storedLocally,
            style: TextStyle(fontSize: 12.5, color: c.fg3),
          ),
        ],
      ),
    );
  }
}

class _MoreShelf extends StatelessWidget {
  const _MoreShelf({
    required this.albums,
    required this.onOpen,
    required this.onHold,
  });
  final List<Album> albums;
  final void Function(Album album, Object heroTag) onOpen;
  final ValueChanged<Album> onHold;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 136 + 12 + AlbumTile.captionHeight(context),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      itemCount: albums.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, i) {
        final tag = ('album-more', albums[i]);
        return SizedBox(
          width: 136,
          child: AlbumTile(
            album: albums[i],
            heroTag: tag,
            onTap: () => onOpen(albums[i], tag),
            onLongPress: () => onHold(albums[i]),
          ),
        );
      },
    ),
  );
}
