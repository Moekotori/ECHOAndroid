import 'package:echo_platform/echo_platform.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/morph_tabs.dart';
import '../../design/match_height_row.dart';
import '../../design/motion.dart';
import '../../design/stagger.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../connect/connected_device.dart';
import '../connect/hub/cast_outputs.dart';
import '../history/history_page.dart';
import '../connect/playback_continuation.dart';
import '../connect/remote_controller.dart';
import '../library/album_page.dart';
import '../library/album_actions.dart';
import '../library/album_tile.dart';
import '../library/track.dart';
import '../library/ios_library_model.dart';
import 'ios_home_sections.dart';
import '../library/library_page.dart';
import '../library/track_tile.dart';
import '../player/player_controller.dart';
import '../settings/settings_controller.dart';
import '../plugins/plugin_controller.dart';
import '../plugins/plugin_surface.dart';
import 'hero_shelf.dart';
import 'decade_shelf.dart';
import 'device_home_sections.dart';
import '../library/unified_search_page.dart';
import 'home_feed.dart';
import 'home_greeting.dart';
import 'home_section.dart';
import 'listening_week_card.dart';
import 'local_shelves.dart';
import 'pc_now_playing_card.dart';
import 'playlist_grid.dart';
import 'section_header.dart';
import 'side_menu.dart';
import 'side_menu_swipe.dart';
import 'spring_banner.dart';
import '../connect/pc_playback_route.dart';
import '../../l10n/localization.dart';

/// 首页：本机 / 已连接电脑两个视角，电脑未连接时只有本机。切换时内容交叉淡入并依次升起。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.remote,
    required this.feed,
    this.catalog,
    this.deviceLibrary,
    this.history,
    required this.onOpenLibrary,
    required this.onOpenRemote,
    this.onOpenPlayer,
    this.lanCast,
    this.menu,
    this.onOpenSearch,
  });

  final RemoteController remote;
  final HomeFeed feed;

  /// 打开专辑页用。没有时点专辑直接播放。
  final LibraryCatalog? catalog;
  final LocalMusicLibrary? deviceLibrary;

  /// 右上角「听歌记录」入口的数据来源；为空时不显示入口。
  final ListeningHistorySource? history;
  final VoidCallback onOpenLibrary, onOpenRemote;
  final VoidCallback? onOpenPlayer;
  final CastOutputs? lanCast;

  /// 侧边菜单：左上角菜单键或在首页上向右滑打开。为空时不显示菜单键。
  final SideMenuServices? menu;

  /// 全局搜索（歌曲、设置和功能），在首页所在的导航栈里打开。
  /// 样例曲库模式下右上角仍打开样例曲库的搜索。
  final ValueChanged<NavigatorState>? onOpenSearch;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _bar = 56.0;
  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  late final _memory = PageMemory.maybeOf(context);
  final _frost = FrostController();
  int _preferredTab = 0;
  int get _tab =>
      _preferredTab == 1 && ConnectedDevice.of(context).name != null ? 1 : 0;

  void _openHistory(ListeningHistorySource history) =>
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          settings: const RouteSettings(name: 'memory/history'),
          builder: (_) => HistoryPage(source: history),
        ),
      );

  @override
  void initState() {
    super.initState();
    _preferredTab = _memory?.index('home/source', 2) ?? 0;
    _scroll.addListener(() => _frost.update(_scroll.offset));
  }

  @override
  void dispose() {
    _position.dispose();
    _frost.dispose();
    super.dispose();
  }

  void _selectTab(int i) {
    if (i == _tab) return;
    setState(() => _preferredTab = i);
    _memory?.write('home/source', i);
  }

  void _resume(HomeMix mix) {
    final r = mix.resume;
    if (r == null) {
      showEchoToast(context, context.l10n.mixComingLater(mix.title));
      return;
    }
    PlayerScope.read(context).play(r.track, from: r.at);
    showEchoToast(context, context.l10n.resumeFrom(formatDuration(r.at)));
  }

  Widget _pcSection() => ListenableBuilder(
    listenable: widget.remote,
    builder: (context, _) {
      final remote = widget.remote;
      final state = remote.connectedPlayback;
      if (state == null) return const SizedBox.shrink();
      if (state.title.isEmpty || state.state == 'stopped') {
        return _tab == 1
            ? SectionHeader(
                title: context.l10n.nothingPlaying,
                action: context.l10n.link,
                onAction: widget.onOpenRemote,
              )
            : const SizedBox.shrink();
      }
      final sampleTrack = remote.preview ? widget.feed.samplePcTrack : null;
      final phone = PlayerScope.read(context);
      VoidCallback? takeOver;
      final showHandoff =
          context
              .dependOnInheritedWidgetOfExactType<SettingsScope>()
              ?.notifier
              ?.flag('handoff') ??
          true;
      if (showHandoff && sampleTrack != null) {
        takeOver = () => phone.play(
          sampleTrack,
          from: Duration(milliseconds: state.positionMs),
        );
      } else if (showHandoff &&
          phone.isNative &&
          !remote.busy &&
          remote.companion?.currentDevice?.canControlPlayback == true &&
          canContinuePcTrack(state, remote.companion)) {
        takeOver = () => remote.continuePlayback(
          (session, isCurrent) =>
              session.currentDevice?.capabilities['guardedQueueHandoff'] == true
              ? handoffQueueToPhone(session, phone, isCurrent)
              : continueOnPhone(session, phone, isCurrent),
          onPc: false,
        );
      }
      return PcNowPlayingCard(
        pc: state,
        capturedAt: remote.receivedAt,
        sampleTrack: sampleTrack,
        onRemote: widget.onOpenRemote,
        onTakeOver: takeOver,
      );
    },
  );

  /// 平板横屏的顶栏只留来源切换，左对齐到内容边；历史和搜索在侧栏里。
  Widget _tabletHeader(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: MorphTabs(
        labels: [context.l10n.local, ?ConnectedDevice.of(context).name],
        index: _tab,
        onChanged: _selectTab,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final device = widget.remote.connectedDevice?.id;
    _position.restore(
      context,
      _tab == 0 ? 'home/local' : 'home/pc/${device ?? 'sample'}',
    );
    return SideMenuSwipe(
      services: useTabletLandscape(context) ? null : widget.menu,
      child: _scrollView(context, pad),
    );
  }

  Widget _springBanner(BuildContext context) {
    if (_tab != 0 || ConnectedDevice.of(context).remoteMode) {
      return const SpringBanner();
    }
    final cast = widget.lanCast;
    final local = SpringBanner(onOpenPlayer: widget.onOpenPlayer);
    if (cast == null) return local;
    return ListenableBuilder(
      listenable: cast,
      child: local,
      builder: (_, child) =>
          cast.active == null ? child! : const SpringBanner(),
    );
  }

  Widget _scrollView(BuildContext context, EdgeInsets pad) {
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: FrostedHeaderDelegate(
            extent: pad.top + _bar,
            frost: _frost,
            child: Padding(
              padding: EdgeInsets.only(top: pad.top),
              child: SizedBox(
                height: _bar,
                child: useTabletLandscape(context)
                    ? _tabletHeader(context)
                    : Row(
                        children: [
                          const SizedBox(width: 8),
                          if (widget.menu case final menu?)
                            EchoIconButton(
                              icon: Icons.menu_rounded,
                              label: context.l10n.menu,
                              onTap: () => showSideMenu(context, menu),
                            )
                          else
                            const SizedBox(width: 40),
                          Expanded(
                            child: Center(
                              child: MorphTabs(
                                labels: [
                                  context.l10n.local,
                                  ?ConnectedDevice.of(context).name,
                                ],
                                index: _tab,
                                onChanged: _selectTab,
                              ),
                            ),
                          ),
                          if (widget.history case final history?)
                            EchoIconButton(
                              icon: Icons.history_rounded,
                              label: context.l10n.listeningHistory,
                              onTap: () => _openHistory(history),
                            ),
                          EchoIconButton(
                            icon: Icons.search_rounded,
                            label: context.l10n.search,
                            onTap: () {
                              final search = widget.onOpenSearch;
                              if (search != null &&
                                  (widget.deviceLibrary != null ||
                                      widget.catalog == null)) {
                                search(Navigator.of(context));
                              } else if (widget.deviceLibrary
                                  case final library?) {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        UnifiedSearchPage(library: library),
                                  ),
                                );
                              } else if (widget.catalog case final catalog?) {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute<void>(
                                    builder: (context) => Scaffold(
                                      appBar: AppBar(
                                        title: Text(context.l10n.searchLibrary),
                                      ),
                                      body: MediaQuery.removePadding(
                                        context: context,
                                        removeTop: true,
                                        child: LibraryPage(
                                          catalog: catalog,
                                          focusSearch: true,
                                          initialSource: _tab,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              } else {
                                widget.onOpenLibrary();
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
        if (EchoColors.of(context).springChime)
          SliverToBoxAdapter(child: _springBanner(context)),
        SliverToBoxAdapter(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 380)),
            reverseDuration: Motion.of(context, Motion.fast),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Motion.exit,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: [...previous, ?current],
            ),
            child: KeyedSubtree(
              key: ValueKey(_tab),
              child: _tab == 0 ? _localSections() : _pcSections(),
            ),
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 8)),
      ],
    );
  }

  Widget _albums(List<Album> albums, SourceKind kind) => _AlbumShelf(
    albums: albums,
    queue: widget.feed.queue,
    kind: kind,
    catalog: widget.catalog,
  );

  Widget _localSections() {
    if (IosLibraryScope.maybeOf(context) case final ios?) {
      return IosHomeSections(
        library: ios,
        compose: _composeLocal,
        openLibrary: widget.onOpenLibrary,
      );
    }
    if (widget.deviceLibrary case final library?) {
      return DeviceHomeSections(
        library: library,
        openLibrary: widget.onOpenLibrary,
        compose: (sections, status) => _composeLocal({
          HomeSection.greeting: const HomeGreeting(),
          ...sections,
        }, status),
      );
    }
    final feed = widget.feed;
    final device = ConnectedDevice.of(context);
    final l10n = context.l10n;
    final mixes = feed.mixes
        .where((m) => m.source == SourceKind.device || device.sample)
        .toList();
    if (mixes.isEmpty && feed.recentAlbums.isEmpty && feed.frequent.isEmpty) {
      return _composeLocal(
        {},
        Center(
          child: TextButton(
            onPressed: widget.onOpenLibrary,
            child: Text(
              widget.remote.pcOutputOnly
                  ? l10n.linkBrowsePc
                  : l10n.openLocalLibrary,
            ),
          ),
        ),
      );
    }
    return _composeLocal({
      HomeSection.greeting: HomeGreeting(week: feed.week),
      if (mixes.isNotEmpty)
        HomeSection.mixes: HeroShelf(mixes: mixes, onTap: _resume),
      if (feed.recentAlbums.isNotEmpty)
        HomeSection.added: _group(
          SectionHeader(
            title: l10n.recentlyAdded,
            action: l10n.all,
            onAction: widget.onOpenLibrary,
          ),
          _albums(feed.recentAlbums, SourceKind.device),
        ),
      if (feed.frequent.isNotEmpty)
        HomeSection.frequent: _group(
          SectionHeader(
            title: l10n.mostPlayedTracks,
            action: l10n.playHistory,
            onAction: switch (widget.history) {
              final history? => () => _openHistory(history),
              null => () => showEchoToast(context, l10n.historyComingLater),
            },
          ),
          _Frequent(plays: feed.frequent, queue: feed.queue),
        ),
      if (feed.week case final week?)
        HomeSection.week: ListeningWeekCard(week: week),
      if (feed.artists.isNotEmpty)
        HomeSection.artists: _group(
          SectionHeader(title: l10n.mostPlayedArtists),
          ArtistShelf(
            artists: feed.artists,
            onTap: (a) =>
                showEchoToast(context, l10n.namedArtistPageComingLater(a.name)),
          ),
        ),
      if (feed.playlists.isNotEmpty)
        HomeSection.playlists: _group(
          SectionHeader(
            title: l10n.myPlaylists,
            action: l10n.all,
            onAction: () => showEchoToast(context, l10n.playlistsComingLater),
          ),
          PlaylistGrid(
            playlists: feed.playlists,
            onTap: (p) =>
                showEchoToast(context, l10n.namedPlaylistComingLater(p.name)),
          ),
        ),
      if (feed.forgotten.isNotEmpty)
        HomeSection.forgotten: _group(
          SectionHeader(title: l10n.longTimeNoListen),
          _albums(feed.forgotten, SourceKind.device),
        ),
      if (feed.decades.isNotEmpty)
        HomeSection.decades: _group(
          SectionHeader(title: l10n.byDecade),
          DecadeShelf(
            decades: feed.decades,
            onTap: (d) =>
                showEchoToast(context, l10n.decadeFilterComingLater(d.label)),
          ),
        ),
      if (feed.qualityCounts.isNotEmpty)
        HomeSection.quality: _group(
          SectionHeader(
            title: l10n.localLibrary,
            action: l10n.library,
            onAction: widget.onOpenLibrary,
          ),
          QualityGrid(
            counts: feed.qualityCounts,
            onTap: (_) => widget.onOpenLibrary(),
          ),
        ),
    }, null);
  }

  Widget _composeLocal(Map<HomeSection, Widget> native, Widget? status) {
    // Read the scope from a mounted builder, including when a native feed completes.
    return Builder(
      builder: (context) {
        final controller = PluginScope.maybeOf(context);
        final blocks = {
          for (final entry in native.entries) entry.key.key: entry.value,
        };
        final entries = controller?.surfaces('home') ?? const <SurfaceEntry>[];
        for (final entry in entries) {
          blocks[controller!.surfaceKey(entry)] = PluginSurfaceCard(
            entry: entry,
          );
        }
        final keys = controller?.orderedComponents('home') ?? blocks.keys;
        final visible = keys.where(
          (key) =>
              blocks.containsKey(key) &&
              controller?.componentHidden(key) != true,
        );
        final keys2 = visible.toList();
        final tablet = useTabletLandscape(context);
        final rows = <Widget>[];
        for (var i = 0; i < keys2.length; i++) {
          final key = keys2[i];
          final next = i + 1 < keys2.length ? keys2[i + 1] : null;
          // 平板横屏「常听的歌」与近 7 天卡相邻时并排，卡片拉到与列表同高。
          final pair = tablet ? _pairFrequentWeek(blocks, key, next) : null;
          if (pair != null) {
            rows.add(
              StaggerIn(key: ValueKey('$key+$next'), order: i, child: pair),
            );
            i++;
            continue;
          }
          rows.add(
            StaggerIn(key: ValueKey(key), order: i, child: blocks[key]!),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...rows,
            // 加载条、重试和空态之间淡入淡出，不随数据到达突然跳走。
            Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: status ?? const SizedBox(width: double.infinity),
            ),
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }

  Widget? _pairFrequentWeek(
    Map<String, Widget> blocks,
    String key,
    String? next,
  ) {
    final frequent = HomeSection.frequent.key, week = HomeSection.week.key;
    if (next == null || {key, next}.length != 2) return null;
    if (!{key, next}.containsAll([frequent, week])) return null;
    final card = blocks[week];
    final list = blocks[frequent];
    if (card is! ListeningWeekCard || list == null) return null;
    return MatchHeightRow(
      leadFraction: .62,
      gap: 8,
      lead: list,
      trail: Padding(
        padding: const EdgeInsets.fromLTRB(0, 28, 16, 0),
        child: ListeningWeekCard(
          week: card.week,
          today: card.today,
          tall: true,
        ),
      ),
    );
  }

  Widget _pcSections() {
    final device = ConnectedDevice.of(context);
    final albums = widget.feed.pcAlbums;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggerIn(order: 0, child: _pcSection()),
        if (device.sample && albums.isNotEmpty)
          StaggerIn(
            order: 1,
            child: _group(
              SectionHeader(
                title: context.l10n.recentlyAdded,
                action: context.l10n.library,
                onAction: widget.onOpenLibrary,
              ),
              _albums(albums, SourceKind.pc),
            ),
          ),
      ],
    );
  }

  Widget _group(Widget heading, Widget content) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [heading, content],
  );
}

class _AlbumShelf extends StatelessWidget {
  const _AlbumShelf({
    required this.albums,
    required this.queue,
    required this.kind,
    this.catalog,
  });
  final List<Album> albums;
  final List<Track> queue;
  final SourceKind kind;
  final LibraryCatalog? catalog;

  void _open(BuildContext context, Album album, Object tag) {
    final catalog = this.catalog;
    final source = catalog?.sources.where((s) => s.kind == kind).firstOrNull;
    if (catalog == null || source == null) {
      playFromLibrary(context, kind, album.lead, queue);
      return;
    }
    openAlbum(
      context,
      catalog: catalog,
      source: source,
      album: album,
      heroTag: tag,
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = this.catalog;
    final source = catalog?.sources.where((s) => s.kind == kind).firstOrNull;
    return _shelf(context, catalog, source);
  }

  Widget _shelf(
    BuildContext context,
    LibraryCatalog? catalog,
    LibrarySource? source,
  ) {
    if (!useTabletLandscape(context)) {
      return _row(context, catalog, source, 124);
    }
    // 平板横屏按可用宽度排整数张，左右两端和推荐卡对齐。
    return LayoutBuilder(
      builder: (context, box) {
        final avail = box.maxWidth - 32;
        final count = ((avail + 12) / (176 + 12)).floor().clamp(3, 8);
        return _row(
          context,
          catalog,
          source,
          (avail - 12 * (count - 1)) / count,
        );
      },
    );
  }

  Widget _row(
    BuildContext context,
    LibraryCatalog? catalog,
    LibrarySource? source,
    double side,
  ) => SizedBox(
    height: side + 12 + AlbumTile.captionHeight(context),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      itemCount: albums.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, i) => SizedBox(
        width: side,
        child: AlbumTile(
          album: albums[i],
          heroTag: ('album-home', kind, albums[i]),
          onTap: () =>
              _open(context, albums[i], ('album-home', kind, albums[i])),
          onLongPress: catalog == null || source == null
              ? null
              : () => showAlbumActions(
                  context,
                  catalog: catalog,
                  source: source,
                  album: albums[i],
                ),
        ),
      ),
    ),
  );
}

class _Frequent extends StatelessWidget {
  const _Frequent({required this.plays, required this.queue});
  final List<FrequentPlay> plays;
  final List<Track> queue;

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final c = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, box) {
          // 宽屏分两列，左列先排满前一半。
          if (box.maxWidth < 840 || plays.length < 2) {
            return Column(children: _tiles(context, player, c, plays));
          }
          final half = (plays.length + 1) ~/ 2;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final part in [plays.sublist(0, half), plays.sublist(half)])
                Expanded(
                  child: Column(children: _tiles(context, player, c, part)),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _tiles(
    BuildContext context,
    PlayerController player,
    EchoColors c,
    List<FrequentPlay> plays,
  ) => [
    for (final p in plays)
      Builder(
        builder: (context) {
          final current = player.track == p.track;
          return TrackTile(
            track: p.track,
            isCurrent: current,
            playing: player.playing,
            onTap: () =>
                current ? player.toggle() : player.play(p.track, queue: queue),
            subtitle: Row(
              children: [
                Text(
                  context.l10n.playCountValue(p.count),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.l10n.artistThisWeek(p.track.artist),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: c.fg2),
                  ),
                ),
              ],
            ),
            trailing: Padding(
              padding: const EdgeInsets.only(left: 8, right: 8),
              child: _RoundPlay(playing: current && player.playing),
            ),
          );
        },
      ),
  ];
}

class _RoundPlay extends StatelessWidget {
  const _RoundPlay({required this.playing});
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.medium),
        transitionBuilder: (child, anim) => ScaleTransition(
          scale: anim.drive(CurveTween(curve: Motion.spring)),
          child: FadeTransition(opacity: anim, child: child),
        ),
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          key: ValueKey(playing),
          size: 20,
          color: c.fg,
        ),
      ),
    );
  }
}
