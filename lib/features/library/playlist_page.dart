import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/swap.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/presence.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../player/player_controller.dart';
import 'catalog_playlist_actions.dart';
import 'playlist.dart';
import 'playlist_cover.dart';
import 'collection_heading.dart';
import 'track.dart';
import 'track_search_page.dart';
import 'track_menu.dart';
import 'track_tile.dart';
import '../connect/pc_playback_route.dart';
import '../../l10n/localization.dart';
import '../../design/page_surface.dart';

/// 在当前标签的导航栈里推入歌单页。[heroTag] 与来源封面一致时，封面会飞入大图。
void openPlaylist(
  BuildContext context, {
  required Playlist playlist,
  required LibrarySource source,
  LibraryCatalog? catalog,
  Object? heroTag,
}) {
  Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => PlaylistPage(
        playlist: playlist,
        source: source,
        catalog: catalog,
        heroTag: heroTag,
      ),
    ),
  );
}

/// 歌单页：拼贴封面、名字与简介、播放/随机，以及按用户顺序排列的曲目。
class PlaylistPage extends StatefulWidget {
  const PlaylistPage({
    super.key,
    required this.playlist,
    required this.source,
    this.catalog,
    this.heroTag,
  });

  final Playlist playlist;
  final LibrarySource source;

  /// 用于曲目菜单跳转专辑、艺人；为空时菜单不提供这两项。
  final LibraryCatalog? catalog;
  final Object? heroTag;

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  static const _bar = 52.0;

  final _scroll = ScrollController();
  final _frost = FrostController();
  final _offset = ValueNotifier<double>(0);

  /// 页面打开期间歌单可能被加歌，成员以曲库里的最新一份为准。
  late Playlist _list = widget.playlist;
  late final _authoring = playlistAuthoringOf(widget.catalog);

  List<Track> get _tracks => _list.tracks;

  /// 正在收起的那一行：先收起，收完再提交移除，提交后按新的歌单整表重建。
  int? _leaving;
  Future<bool> Function()? _pendingRemove;

  /// 歌单每换一份就加一，行的收起状态随之复位，不会落到下一首上。
  var _revision = 0;

  void _reload() {
    final current = widget.catalog
        ?.playlistsOf(widget.source)
        .where((list) => list.id == _list.id)
        .firstOrNull;
    if (current != null && mounted) {
      setState(() {
        _list = current;
        _revision++;
        _leaving = null;
      });
    }
  }

  Future<void> Function()? _remover(
    int index,
    Future<bool> Function()? remove,
  ) => remove == null
      ? null
      : () async {
          if (_leaving != null || !mounted) return;
          setState(() {
            _leaving = index;
            _pendingRemove = remove;
          });
        };

  Future<void> _commitRemove() async {
    final remove = _pendingRemove;
    _pendingRemove = null;
    final ok = await remove?.call() ?? false;
    if (!mounted || _leaving == null) return;
    // 成功时通常已由歌单变更换成新的一份；没等到就主动取一次。失败时展开回来。
    if (ok) _reload();
    if (_leaving != null) setState(() => _leaving = null);
  }

  @override
  void initState() {
    super.initState();
    _authoring?.playlistChanges.addListener(_reload);
    _scroll.addListener(() {
      _offset.value = _scroll.offset;
      _frost.update(_scroll.offset);
    });
  }

  @override
  void dispose() {
    _authoring?.playlistChanges.removeListener(_reload);
    _scroll.dispose();
    _frost.dispose();
    _offset.dispose();
    super.dispose();
  }

  void _play(PlayerController player) {
    final pc = playsOnPc(context, widget.source.kind);
    if (!pc && _tracks.contains(player.track)) {
      player.toggle();
    } else if (_tracks.isNotEmpty) {
      playFromLibrary(context, widget.source.kind, _tracks.first, _tracks);
    }
  }

  void _shuffle(PlayerController player) {
    if (_tracks.isEmpty) return;
    final queue = [..._tracks]..shuffle();
    playFromLibrary(context, widget.source.kind, queue.first, queue);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final landscape = useLandscapeLayout(context, minWidth: 520);
    final cover = landscape
        ? collectionArtworkSize(context)
        : math.min(width - 150, 230.0);
    final player = PlayerScope.of(context);
    final list = _list;
    final authoring = _authoring;
    final catalog = widget.catalog;
    final canEdit =
        catalog != null &&
        authoring != null &&
        authoring.canEdit(widget.source, list);
    final inList = _tracks.contains(player.track);

    Widget art = DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(18)),
        boxShadow: [
          BoxShadow(
            color: Color(0x47000000),
            blurRadius: 36,
            spreadRadius: -14,
            offset: Offset(0, 20),
          ),
        ],
      ),
      child: PlaylistCover(
        covers: list.covers,
        favorites: list.favorites,
        radius: 18,
      ),
    );
    if (widget.heroTag case final tag?) art = Hero(tag: tag, child: art);

    final lead = CollectionHeading.leading(context);
    final pills = <Widget>[
      Expanded(
        child: _Pill(
          icon: inList && player.playing
              ? Icons.pause_rounded
              : Icons.play_arrow_rounded,
          label: inList && player.playing
              ? context.l10n.pause
              : context.l10n.play,
          filled: true,
          onTap: () => _play(player),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: _Pill(
          icon: Icons.shuffle_rounded,
          label: context.l10n.shuffleShort,
          onTap: () => _shuffle(player),
        ),
      ),
    ];
    return PageSurface(
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: pad.top + _bar + 8)),
              SliverToBoxAdapter(
                child: CollectionHeading(
                  landscape: landscape,
                  // 平板上两枚按钮按内容宽度排在简介下方。
                  actions: lead && _tracks.isNotEmpty
                      ? SizedBox(width: 320, child: Row(children: pills))
                      : null,
                  artwork: Center(
                    child: SizedBox.square(dimension: cover, child: art),
                  ),
                  summary: StaggerIn(
                    order: 2,
                    child: Padding(
                      padding: lead
                          ? EdgeInsets.zero
                          : const EdgeInsets.fromLTRB(24, 22, 24, 0),
                      child: Column(
                        crossAxisAlignment: lead
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Text(
                            list.name,
                            textAlign: lead
                                ? TextAlign.start
                                : TextAlign.center,
                            style: TextStyle(
                              fontSize: lead ? 34 : 23,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.4,
                              color: c.fg,
                            ),
                          ),
                          if (list.note.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              list.note,
                              textAlign: lead
                                  ? TextAlign.start
                                  : TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.4,
                                color: c.fg2,
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          Text(
                            _tracks.isEmpty
                                ? context.l10n.emptyPlaylistFromSource(
                                    widget.source.displayName(context.l10n),
                                  )
                                : context.l10n.sourcePlaylistSummary(
                                    widget.source.displayName(context.l10n),
                                    context.l10n.trackCount(_tracks.length),
                                    formatSpan(list.duration, context.l10n),
                                  ),
                            style: TextStyle(fontSize: 12.5, color: c.fg3),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_tracks.isNotEmpty && !lead)
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                      child: Row(children: pills),
                    ),
                  ),
                )
              else if (_tracks.isEmpty)
                SliverToBoxAdapter(
                  child: StaggerIn(
                    order: 3,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(48, 28, 48, 0),
                      child: Column(
                        children: [
                          Text(
                            context.l10n.playlistEmptyDetail,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: c.fg2,
                            ),
                          ),
                          if (canEdit) ...[
                            const SizedBox(height: 16),
                            _Pill(
                              icon: Icons.add_rounded,
                              label: context.l10n.addFromLibrary,
                              onTap: () => addSongsToCatalogPlaylist(
                                context,
                                catalog: catalog,
                                authoring: authoring,
                                source: widget.source,
                                playlist: list,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              SliverList.builder(
                itemCount: _tracks.length,
                itemBuilder: (context, i) {
                  final t = _tracks[i];
                  return StaggerIn(
                    order: 4 + math.min(i, 8),
                    child: Presence(
                      key: ValueKey((_revision, i)),
                      visible: _leaving != i,
                      onHidden: () => unawaited(_commitRemove()),
                      child: SizedBox(
                        height: TrackTile.extent,
                        child: TrackTile(
                          track: t,
                          isCurrent: player.track == t,
                          playing: player.playing,
                          rightPadding: 8,
                          onTap: () =>
                              player.track == t &&
                                  _tracks.indexOf(t) ==
                                      _tracks.lastIndexOf(t) &&
                                  !playsOnPc(context, widget.source.kind)
                              ? player.toggle()
                              : playFromLibrary(
                                  context,
                                  widget.source.kind,
                                  t,
                                  _tracks,
                                  startIndex: i,
                                ),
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
                            onRemoveFromPlaylist: _remover(
                              i,
                              catalogPlaylistRemover(
                                context,
                                catalog: widget.catalog,
                                source: widget.source,
                                playlist: list,
                                track: t,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 12)),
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
                            opacity: ((y - cover - 22) / 26).clamp(0.0, 1.0),
                            child: child,
                          ),
                          child: Text(
                            list.name,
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
                      EchoIconButton(
                        icon: Icons.search_rounded,
                        label: context.l10n.searchLibrary,
                        onTap: () => openTrackSearch(
                          context,
                          list.name,
                          _tracks,
                          widget.source,
                        ),
                      ),
                      if (canEdit)
                        EchoIconButton(
                          icon: Icons.more_horiz_rounded,
                          label: context.l10n.moreActions,
                          onTap: () async {
                            final deleted = await showCatalogPlaylistActions(
                              context,
                              catalog: catalog,
                              authoring: authoring,
                              source: widget.source,
                              playlist: list,
                            );
                            if (deleted && context.mounted) {
                              Navigator.of(context).pop();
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

class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = filled ? c.bg : c.fg;
    return Pressable(
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: filled ? c.fg : c.fg.withValues(alpha: c.isDark ? .1 : .06),
          borderRadius: BorderRadius.circular(23),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SwapIcon(icon, size: 22, color: ink),
            const SizedBox(width: 6),
            ExcludeSemantics(
              child: Swap(
                duration: Motion.fast,
                child: Text(
                  label,
                  key: ValueKey(label),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
