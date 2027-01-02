import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/detail.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../design/toast.dart';
import '../artist_info/artist_about.dart';
import '../artist_info/artist_info.dart';
import '../bands/artist_bands.dart';
import '../connect/pc_playback_route.dart';
import '../home/section_header.dart';
import '../player/player_controller.dart';
import 'album_page.dart';
import 'album_actions.dart';
import 'album_tile.dart';
import 'artist_wall.dart';
import 'device_album_catalog.dart';
import 'device_artist.dart';
import 'library_browse.dart';
import 'collection_heading.dart';
import 'catalog_playlist_actions.dart';
import 'track.dart';
import 'track_search_page.dart';
import 'track_menu.dart';
import 'track_tile.dart';
import '../../l10n/localization.dart';
import '../../design/page_surface.dart';

/// 推入艺人页。[heroTag] 与来源头像一致时，头像会飞入页首。
void openArtist(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySource source,
  required ArtistSummary artist,
  bool fromBand = false,
  Object? heroTag,
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => ArtistPage(
        catalog: catalog,
        source: source,
        artist: artist,
        fromBand: fromBand,
        heroTag: heroTag,
      ),
    ),
  );
}

/// 按名字从来源里收集该艺人的曲目后打开艺人页，供专辑页等只知道艺人名的入口使用。
void openArtistNamed(
  BuildContext context, {
  required LibraryCatalog catalog,
  required LibrarySource source,
  required String name,
}) {
  if (catalog is DeviceAlbumCatalog) {
    openDeviceArtistNamed(context, catalog.library, name);
    return;
  }
  final group = BrowseGroup(name);
  for (final t in catalog.tracksOf(source)) {
    if (t.artist == name) group.tracks.add(t);
  }
  if (group.tracks.isEmpty) {
    showEchoToast(context, context.l10n.noTracksByArtist(name));
    return;
  }
  openArtist(
    context,
    catalog: catalog,
    source: source,
    artist: ArtistSummary(group),
  );
}

/// 艺人页：封面头像与概况，下面是常听曲目、专辑与全部曲目。
class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.catalog,
    required this.source,
    required this.artist,
    this.fromBand = false,
    this.heroTag,
    this.totalTracks,
    this.onPlayTrack,
    this.onAllTracks,
    this.onSearch,
    this.onRetry,
    this.searchPending = false,
    this.loading = false,
  });

  final LibraryCatalog catalog;
  final LibrarySource source;
  final ArtistSummary artist;
  final bool fromBand;
  final Object? heroTag;
  final int? totalTracks;
  final ValueChanged<int>? onPlayTrack;
  final VoidCallback? onAllTracks;
  final VoidCallback? onSearch, onRetry;
  final bool searchPending, loading;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  static const _bar = 52.0;
  static const _topCount = 5;

  final _scroll = ScrollController();
  final _frost = FrostController();
  final _offset = ValueNotifier<double>(0);

  /// 专辑与全部曲目各自可折叠，只在本页内记住。
  var _albumsOpen = true;
  var _tracksOpen = true;

  ArtistSummary get _artist => widget.artist;
  List<Track> get _tracks => _artist.tracks;

  bool get _partial => widget.loading || widget.onRetry != null;
  bool get _truncated =>
      !_partial && (widget.totalTracks ?? 0) > _tracks.length;
  late List<Track> _top;
  late List<Album> _albums;
  late List<String> _albumTitles;
  late Duration _total;

  void _summarize() {
    final played = _tracks.where((t) => t.playCount > 0).toList()
      ..sort((a, b) => b.playCount.compareTo(a.playCount));
    _top = played.take(_topCount).toList();
    _albums = [..._artist.albums]
      ..sort((a, b) => (b.year ?? -1).compareTo(a.year ?? -1));
    _albumTitles = [for (final album in _albums) album.title];
    _total = _tracks.fold(Duration.zero, (s, t) => s + t.duration);
  }

  @override
  void didUpdateWidget(ArtistPage old) {
    super.didUpdateWidget(old);
    if (_artist != old.artist) _summarize();
  }

  @override
  void initState() {
    super.initState();
    _summarize();
    _scroll.addListener(() {
      _offset.value = _scroll.offset;
      _frost.update(_scroll.offset);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _frost.dispose();
    _offset.dispose();
    super.dispose();
  }

  /// 点常听曲目时，队列从常听排行接到其余曲目。
  List<Track> _ordered() => [
    ..._top,
    for (final t in _tracks)
      if (!_top.contains(t)) t,
  ];

  void _tapTrack(PlayerController player, Track t, List<Track> queue) {
    if (player.track == t && !playsOnPc(context, widget.source.kind)) {
      player.toggle();
    } else {
      playFromLibrary(context, widget.source.kind, t, queue);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final landscape = useLandscapeLayout(context, minWidth: 520);
    final avatar = landscape
        ? collectionArtworkSize(context)
        : math.min(width * .46, 196.0);
    final player = PlayerScope.of(context);
    final heroTop = pad.top + _bar;
    var order = 3;

    return PageSurface(
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: heroTop + 8)),
              SliverToBoxAdapter(
                child: ArtistAbout(
                  // 乐队入口使用离线阵容，联网开关只授权乐队资料查询。
                  name: _partial || widget.fromBand ? '' : _artist.group.name,
                  albums: widget.fromBand ? const [] : _albumTitles,
                  heading: (context, portrait) => CollectionHeading(
                    landscape: landscape,
                    artwork: _Avatar(
                      artist: _artist,
                      size: avatar,
                      heroTag: widget.heroTag,
                      offset: _offset,
                      portrait: portrait,
                    ),
                    summary: StaggerIn(
                      order: 2,
                      child: _Heading(
                        artist: _artist,
                        trackCount: widget.totalTracks ?? _tracks.length,
                        partial: _partial,
                        total: _total,
                      ),
                    ),
                  ),
                ),
              ),
              if (_artist.group.name.isNotEmpty)
                SliverToBoxAdapter(
                  child: ArtistBands(
                    name: _artist.group.name,
                    count: widget.totalTracks ?? _tracks.length,
                    cover: _artist.cover,
                    includeLocal: widget.source.kind == SourceKind.device,
                    onArtist: (context, name) => openArtistNamed(
                      context,
                      catalog: widget.catalog,
                      source: widget.source,
                      name: name,
                    ),
                  ),
                ),
              if (widget.onRetry != null)
                SliverToBoxAdapter(
                  child: Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(context.l10n.retry),
                      onPressed: widget.onRetry,
                    ),
                  ),
                ),
              if (!_partial && _top.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: order++,
                    child: SectionHeader(title: context.l10n.frequentlyPlayed),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 6)),
                SliverList.builder(
                  itemCount: _top.length,
                  itemBuilder: (context, i) {
                    final t = _top[i];
                    return StaggerIn(
                      order: order + math.min(i, 4),
                      child: _RankedRow(
                        rank: i + 1,
                        track: t,
                        isCurrent: player.track == t,
                        playing: player.playing,
                        onTap: () => _tapTrack(player, t, _ordered()),
                      ),
                    );
                  },
                ),
              ],
              ...[
                SliverToBoxAdapter(
                  child: SectionHeader(
                    title: _partial || _truncated
                        ? context.l10n.albums
                        : context.l10n.albumListCount(_albums.length),
                    expanded: _albumsOpen,
                    onToggle: () => setState(() => _albumsOpen = !_albumsOpen),
                  ),
                ),
                SliverToBoxAdapter(
                  child: AnimatedSize(
                    duration: Motion.medium,
                    curve: Motion.emphasized,
                    alignment: Alignment.topCenter,
                    child: !_albumsOpen
                        ? const SizedBox(width: double.infinity)
                        : _AlbumShelf(
                            onHold: (a) => showAlbumActions(
                              context,
                              catalog: widget.catalog,
                              source: widget.source,
                              album: a,
                            ),
                            albums: _albums,
                            onOpen: (a, tag) => openAlbum(
                              context,
                              catalog: widget.catalog,
                              source: widget.source,
                              album: a,
                              heroTag: tag,
                            ),
                          ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SectionHeader(
                  title: _truncated
                      ? context.l10n.trackCount(_tracks.length)
                      : context.l10n.allTracksCount(
                          widget.totalTracks ?? _tracks.length,
                        ),
                  expanded: _tracksOpen,
                  action: widget.onAllTracks == null
                      ? null
                      : context.l10n.allTracksCount(widget.totalTracks!),
                  onAction: widget.onAllTracks,
                  onToggle: () => setState(() => _tracksOpen = !_tracksOpen),
                ),
              ),
              if (_tracksOpen) ...[
                const SliverToBoxAdapter(child: SizedBox(height: 6)),
                SliverFixedExtentList.builder(
                  itemExtent: TrackTile.extent,
                  itemCount: _tracks.length,
                  itemBuilder: (context, i) {
                    final t = _tracks[i];
                    return TrackTile(
                      track: t,
                      isCurrent: player.track == t,
                      playing: player.playing,
                      onTap: () {
                        if (widget.onPlayTrack == null || player.track == t) {
                          _tapTrack(player, t, _tracks);
                        } else {
                          widget.onPlayTrack!(i);
                        }
                      },
                      onMore: () => showTrackMenu(
                        context,
                        track: t,
                        source: widget.source,
                        catalog: widget.catalog,
                        onPlaylist: catalogPlaylistAdder(
                          context,
                          catalog: widget.catalog,
                          source: widget.source,
                          track: t,
                        ),
                        inArtist: true,
                      ),
                    );
                  },
                ),
              ],
              if (_tracksOpen && _partial)
                SliverToBoxAdapter(
                  child: widget.onRetry != null
                      ? Center(
                          child: TextButton(
                            onPressed: widget.onRetry,
                            child: Text(context.l10n.retry),
                          ),
                        )
                      : const LinearProgressIndicator(),
                ),
              SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 24)),
            ],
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
                            opacity: ((y - avatar - 30) / 26).clamp(0.0, 1.0),
                            child: child,
                          ),
                          child: Text(
                            _artist.displayName(context.l10n),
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
                      if (_artist.group.name.isNotEmpty &&
                          widget.source.kind == SourceKind.device)
                        ArtistBandMenu(_artist.group.name),
                      if (widget.searchPending)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        EchoIconButton(
                          icon: Icons.search_rounded,
                          label: context.l10n.searchLibrary,
                          onTap:
                              widget.onSearch ??
                              () => openTrackSearch(
                                context,
                                _artist.displayName(context.l10n),
                                _tracks,
                                widget.source,
                              ),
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

class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.artist,
    required this.size,
    required this.heroTag,
    required this.offset,
    required this.portrait,
  });
  final ArtistSummary artist;
  final double size;
  final Object? heroTag;
  final ValueNotifier<double> offset;
  final ArtistPortraitSource? portrait;

  @override
  Widget build(BuildContext context) {
    Widget image = ArtistAvatar(artist: artist, portrait: portrait);
    if (heroTag != null) image = Hero(tag: heroTag!, child: image);
    return SpringDetail(
      size: size,
      concert: true,
      artwork: ValueListenableBuilder<double>(
        valueListenable: offset,
        child: image,
        builder: (context, y, child) {
          final scale = y < 0
              ? 1 + math.min(-y, 160) / 700
              : 1 - (y / size).clamp(0.0, 1.0) * .12;
          return Opacity(
            opacity: 1 - (y / (size * 1.1)).clamp(0.0, 1.0) * .7,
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
    required this.artist,
    required this.trackCount,
    required this.partial,
    required this.total,
  });
  final ArtistSummary artist;
  final int trackCount;
  final bool partial;
  final Duration total;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final stats = [
      if (partial || trackCount == artist.tracks.length)
        (partial ? '…' : '${artist.albums.length}', context.l10n.albums),
      ('$trackCount', context.l10n.tracks),
      if (partial || trackCount == artist.tracks.length)
        (
          partial ? '…' : formatSpan(total, context.l10n),
          context.l10n.duration,
        ),
      if (!partial && artist.plays > 0)
        ('${artist.plays}', context.l10n.playsLabel),
    ];
    final lead = CollectionHeading.leading(context);
    return Padding(
      padding: lead
          ? EdgeInsets.zero
          : const EdgeInsets.fromLTRB(24, 22, 24, 0),
      child: Column(
        crossAxisAlignment: lead
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          Text(
            artist.displayName(context.l10n),
            textAlign: lead ? TextAlign.start : TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: lead ? 38 : 30,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -.8,
              color: c.fg,
            ),
          ),
          const SizedBox(height: 16),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < stats.length; i++) ...[
                  if (i > 0)
                    Container(
                      width: 1,
                      height: 22,
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      color: c.hair,
                    ),
                  Column(
                    crossAxisAlignment: lead
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    children: [
                      Text(
                        stats[i].$1,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.3,
                          color: c.fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        stats[i].$2,
                        style: TextStyle(fontSize: 11, color: c.fg3),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 常听曲目行：名次 + 小封面 + 标题/专辑 + 播放次数。
class _RankedRow extends StatelessWidget {
  const _RankedRow({
    required this.rank,
    required this.track,
    required this.isCurrent,
    required this.playing,
    required this.onTap,
  });
  final int rank;
  final Track track;
  final bool isCurrent, playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = isCurrent ? c.tintInk(track.cover.hue) : c.fg;
    return Pressable(
      scale: .98,
      onTap: onTap,
      semanticLabel: context.l10n.rankedTrack(
        rank,
        track.title,
        context.l10n.playCountValue(track.playCount),
      ),
      child: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  '$rank',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: isCurrent ? ink : c.fg3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox.square(
                dimension: 44,
                child: CoverImage(track.cover, radius: 8),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: c.fg2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                context.l10n.playCountValue(track.playCount),
                style: TextStyle(
                  fontSize: 12,
                  color: c.fg3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlbumShelf extends StatelessWidget {
  const _AlbumShelf({
    required this.albums,
    required this.onOpen,
    required this.onHold,
  });
  final List<Album> albums;
  final void Function(Album album, Object heroTag) onOpen;
  final ValueChanged<Album> onHold;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 148 + 12 + AlbumTile.captionHeight(context),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      itemCount: albums.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, i) {
        final tag = ('artist-album', albums[i]);
        return SizedBox(
          width: 148,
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
