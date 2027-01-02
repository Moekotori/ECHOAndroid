import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../design/echo_haptics.dart';
import '../../design/remembered_scroll.dart';

import '../../design/page_memory.dart';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/spring_chime/art.dart';

import '../../design/adaptive_layout.dart';
import '../../design/empty_state.dart';
import '../../design/frosted_header.dart';
import '../../design/morph_tabs.dart';
import '../../design/motion.dart';
import '../../design/search_field.dart';
import '../../design/search_reveal.dart';
import '../../design/sort_motion.dart';
import '../../design/stagger.dart';
import '../../design/text_switch.dart';
import '../../design/toast.dart';
import '../connect/connected_device.dart';
import '../bands/band_browser.dart';
import '../player/player_controller.dart';
import 'album_page.dart';
import 'album_actions.dart';
import 'album_tile.dart';
import 'artist_page.dart';
import 'artist_wall.dart';
import 'catalog_playlist_actions.dart';
import 'library_browse.dart';
import 'track_search.dart';
import 'library_browse_sheet.dart';
import 'library_tabs.dart';
import 'list_jump.dart';
import 'pc_library_folders.dart';
import 'playlist_page.dart';
import 'playlist.dart';
import 'playlist_name_sheet.dart';
import 'track_search_page.dart';
import 'playlists_grid.dart';
import 'alpha_index.dart';
import 'track.dart';
import 'track_menu.dart';
import 'track_tile.dart';
import '../connect/pc_playback_route.dart';
import '../connect/remote_mode_toggle.dart';
import '../../l10n/localization.dart';

/// 曲库页：曲目/歌单/专辑/艺人/文件夹，本机与 PC 曲库分开切换，不混排。
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.catalog,
    this.focusSearch = false,
    this.initialSource = 0,
  });
  final LibraryCatalog catalog;
  final bool focusSearch;
  final int initialSource;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _Listing {
  _Listing(this.tracks, int view, LibraryBrowse options) {
    if (view == _LibraryPageState._playlists ||
        view == _LibraryPageState._bands) {
      return;
    }
    if (view != 0) {
      groups = browseGroups(tracks, view, options);
      return;
    }
    final indexed = options.sort == BrowseSort.title;
    var offset = 0.0;
    String? last;
    for (final t in tracks) {
      // 不插分组标题，只记下每个首字母第一首的位置供索引跳转。
      if (indexed && t.indexKey != last) {
        last = t.indexKey;
        offsets[last] = offset;
      }
      offset += TrackTile.extent;
    }
  }

  final List<Track> tracks;
  final offsets = <String, double>{};
  List<BrowseGroup> groups = const [];
  List<Playlist> playlists = const [];
  late final artists = [for (final g in groups) ArtistSummary(g)];

  /// 播放最多的艺人；曲库太小或从未播放时不单独突出。
  late final ArtistSummary? spotlight = () {
    if (artists.length < 4) return null;
    final top = artists.reduce((a, b) => b.plays > a.plays ? b : a);
    return top.plays > 0 ? top : null;
  }();
  late final letters = offsets.keys.toSet();
}

String _grouped(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

class _LibraryPageState extends State<LibraryPage>
    with TickerProviderStateMixin {
  /// 视图编号沿用原有含义（0 曲目、1 专辑、2 艺人、3 文件夹），歌单为 4，流派为 5；
  /// 标签的顺序和显示与否来自设置「曲库 · 标签」，见 [LibraryTabLayout]。
  static const _playlists = 4;
  static const _folders = 3;
  static const _genres = 5;
  static const _bands = 6;
  List<LibraryTab> _tabs = LibraryTab.values;

  /// 没记住上次的标签时，打开排在最前的标签。
  bool _openFirstTab = false;
  static const _bar = 52.0;
  static const _sourceRow = 40.0;

  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  late final _memory = PageMemory.maybeOf(context);
  String? _preferredSource;
  String _browseKey((String, int) scope) =>
      'catalog/${Uri.encodeComponent(scope.$1)}/${scope.$2}';
  final _trackList = GlobalKey();
  final _frost = FrostController();
  final _letter = ValueNotifier<String?>(null);

  /// 索引条平时隐藏，滚动时浮现，停下片刻后淡出。
  final _railShown = ValueNotifier(false);
  Timer? _railHide;
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  );
  late final _sortMotion = SortMotion(vsync: this);
  int _view = 0;
  late int _source = widget.initialSource;

  /// 页内搜索开关。只有搜索键、返回拦截和右侧浮钮订阅它，开关时不重建整页。
  late final _searchOpen = ValueNotifier(widget.focusSearch);
  bool get _searching => _searchOpen.value;
  late final _revealMotion = AnimationController(
    vsync: this,
    value: widget.focusSearch ? 1 : 0,
  );
  late final _reveal = searchRevealCurve(_revealMotion);
  final _search = TextEditingController();
  var _terms = <String>[];
  final _searchIndex = TrackSearchIndex();
  List<Track>? _orderedFrom;
  (BrowseSort, bool)? _orderKey;
  List<Track> _orderedTracks = const [];

  void _queryChanged(String input) {
    final terms = searchTerms(input);
    // 只多打了空格或重复词时结果不变，不必重算。
    if (_view != _bands && listEquals(terms, _terms)) return;
    _terms = terms;
    setState(() => _listing = _load());
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// 搜索或筛选后没有结果：有筛选时先说筛选，搜索词可就地清除。
  EchoEmptyState _noMatches() {
    final l10n = context.l10n;
    final query = _search.text.trim();
    void clearSearch() {
      _search.clear();
      _queryChanged('');
    }

    if (_applied.filtered) {
      return EchoEmptyState(
        icon: Icons.filter_list_rounded,
        title: l10n.noMatchingTracks,
        action: l10n.clearFilters,
        onAction: () => _apply(_applied.withoutFilters()),
        secondary: query.isEmpty ? null : l10n.clearSearch,
        onSecondary: clearSearch,
      );
    }
    return EchoEmptyState(
      icon: Icons.search_rounded,
      title: l10n.searchNoResultsTitle(query),
      detail: l10n.searchNoResultsDetail,
      secondary: l10n.clearSearch,
      onSecondary: clearSearch,
    );
  }

  void _toggleSearch() {
    final open = !_searching;
    _searchOpen.value = open;
    playSearchReveal(context, _revealMotion, open: open);
    if (open) {
      if (_view != _bands) _warmSearchIndex();
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
      if (_search.text.isNotEmpty) {
        _search.clear();
        _queryChanged('');
      }
    }
  }

  /// 打开搜索后分批建好搜索键，第一次按键不用临时拼整库的字符串。
  /// 等展开动画结束再开始，每批约 1 ms，批间让出一帧，不和动画抢时间。
  Timer? _warm;
  void _warmSearchIndex() {
    _warm?.cancel();
    final tracks = widget.catalog.tracksOf(_sources[_source]);
    const chunk = 800;
    void step(int from) {
      if (!mounted || !_searching || from >= tracks.length) return;
      final end = math.min(from + chunk, tracks.length);
      _searchIndex.prepare(tracks.getRange(from, end));
      _warm = Timer(const Duration(milliseconds: 16), () => step(end));
    }

    _warm = Timer(Motion.of(context, Motion.medium), () => step(0));
  }

  late _Listing _listing = _load();

  List<LibrarySource> get _sources => [
    for (final source in widget.catalog.sources)
      if (source.kind == SourceKind.device ||
          ConnectedDevice.of(context).sample)
        source,
  ];

  final _options = <(String, int), LibraryBrowse>{};
  List<BrowseSort> get _sorts => switch (_view) {
    _playlists => [BrowseSort.original, BrowseSort.name, BrowseSort.count],
    0 => BrowseSort.tracks,
    1 => BrowseSort.albums,
    _ => BrowseSort.groups,
  };
  (String, int) get _scope => (_sources[_source].id, _view);
  LibraryBrowse get _applied => _options.putIfAbsent(
    _scope,
    () =>
        LibraryBrowse.recall(
          _memory?.read<String>('${_browseKey(_scope)}/browse'),
        ) ??
        LibraryBrowse(_sorts.first),
  );
  bool get _showIndex => _view == 0 && _listing.offsets.isNotEmpty;

  _Listing _load() {
    final applied = _applied;
    if (_view == _bands) return _Listing(const [], _view, applied);
    if (_view == _playlists) {
      final lists = widget.catalog.playlistsOf(_sources[_source]).where((list) {
        final text = '${list.name}\n${list.note}'.toLowerCase();
        return _terms.every(text.contains) &&
            (!applied.filtered || list.tracks.any(applied.matches));
      }).toList();
      if (applied.sort != BrowseSort.original) {
        lists.sort((a, b) {
          final cmp = applied.sort == BrowseSort.count
              ? a.tracks.length.compareTo(b.tracks.length)
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          return cmp == 0
              ? a.id.compareTo(b.id)
              : applied.descending
              ? -cmp
              : cmp;
        });
      }
      return _Listing(const [], _view, applied)
        ..playlists = applied.sort == BrowseSort.original && applied.descending
            ? lists.reversed.toList()
            : lists;
    }
    final source = _sources[_source];
    final raw = widget.catalog.tracksOf(source);
    Iterable<Track> ordered = raw;
    if (_view == 0 && applied.sort != BrowseSort.title) {
      if (!identical(_orderedFrom, raw) ||
          _orderKey != (applied.sort, applied.descending)) {
        _orderedFrom = raw;
        _orderKey = (applied.sort, applied.descending);
        _orderedTracks = [...raw]..sort(applied.compareTracks);
      }
      ordered = _orderedTracks;
    } else if (_view == 0 && applied.descending) {
      ordered = raw.reversed;
    }
    final key = (source.id, _view, applied, raw, raw.length);
    if (_terms.isEmpty && _unfilteredKey == key) return _unfiltered!;
    // 搜索词只是在上一次的基础上变长（每个旧词都包含在某个新词里）时，
    // 新结果一定是上一次结果的子集，只在上一次结果里继续筛。
    final narrowing =
        _matchedKey == key &&
        _matchedTerms.every((old) => _terms.any((term) => term.contains(old)));
    final tracks = narrowing
        ? _matchedTracks
              .where((t) => _searchIndex.matches(t, _terms))
              .toList(growable: false)
        : ordered
              .where(
                (t) => applied.matches(t) && _searchIndex.matches(t, _terms),
              )
              .toList(growable: false);
    _matchedKey = key;
    _matchedTerms = _terms;
    _matchedTracks = tracks;
    final listing = _Listing(tracks, _view, applied);
    if (_terms.isEmpty) {
      _unfilteredKey = key;
      _unfiltered = listing;
    }
    return listing;
  }

  /// 上一次筛选的输入、搜索词与结果，供继续输入时缩小范围。
  Object? _matchedKey;
  List<String> _matchedTerms = const [];
  List<Track> _matchedTracks = const [];

  /// 不带搜索词的完整列表：清空或收起搜索时直接换回，不再整库重算。
  Object? _unfilteredKey;
  _Listing? _unfiltered;

  /// 换排序或筛选：回到列表顶部，屏幕上的项滑到新位置，不重播整页入场。
  void _apply(LibraryBrowse options) {
    _sortMotion.capture(context);
    setState(() {
      _options[_scope] = options;
      _memory?.write('${_browseKey(_scope)}/browse', options.snapshot());
      _listing = _load();
    });
    _position.reset();
    _letter.value = _showIndex ? _listing.offsets.keys.first : null;
  }

  Future<void> _browse() async {
    final scope = _scope;
    final source = _sources[_source];
    final options = await showLibraryBrowse(
      context,
      applied: _applied,
      sorts: _sorts,
      formats: libraryFormats,
      matchingCount: _view == _playlists
          ? null
          : (draft) => widget.catalog
                .tracksOf(source)
                .where(
                  (track) =>
                      draft.matches(track) &&
                      _searchIndex.matches(track, _terms),
                )
                .length,
    );
    if (!mounted || options == null) return;
    // 等弹层收起再换，重排完整露出来。
    await SortMotion.afterSheet(context);
    if (mounted && scope == _scope) _apply(options);
  }

  @override
  void initState() {
    super.initState();
    _view = _memory?.index('catalog/view', 7) ?? _view;
    _openFirstTab = _memory?.read<num>('catalog/view') == null;
    _preferredSource = _memory?.read<String>('catalog/source');
    _scroll.addListener(_onScroll);
    playlistAuthoringOf(
      widget.catalog,
    )?.playlistChanges.addListener(_playlistsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ruleHeight = EchoColors.of(context).springChime ? SpringRule.height : 0;
    _tabs = LibraryTabLayout.maybeOf(
      context,
    ).visibleWhere((tab) => tab.view != null);
    // 当前视图在设置里被隐藏时，落到第一个仍显示的标签。
    if (_openFirstTab || !_tabs.any((tab) => tab.view == _view)) {
      _openFirstTab = false;
      _view = _tabs.first.view!;
      _listing = _load();
    }
    final sources = _sources;
    final desired = sources.indexWhere(
      (source) => source.id == _preferredSource,
    );
    final next = desired >= 0
        ? desired
        : (_source >= sources.length ? 0 : _source);
    if (next != _source) {
      _source = next;
      _listing = _load();
    }
    if (_entrance.status == AnimationStatus.dismissed) _replayEntrance();
  }

  void _replayEntrance() {
    if (Motion.reduced(context)) {
      _entrance.value = 1;
    } else {
      _entrance.forward(from: 0);
    }
  }

  void _onScroll() {
    final y = _scroll.offset;
    _frost.update(y);
    String? current;
    for (final e in _listing.offsets.entries) {
      if (e.value + _ruleHeight <= y + 1) current = e.key;
    }
    _letter.value = _view == 0 ? current : null;
    if (_showIndex) {
      _railShown.value = true;
      _railHide?.cancel();
      _railHide = Timer(const Duration(milliseconds: 1400), () {
        _railShown.value = false;
      });
    }
  }

  void _reset({bool quick = false}) {
    if (quick) _position.reset();
    _letter.value = _showIndex ? _listing.offsets.keys.first : null;
    _entrance.duration = quick
        ? Motion.of(context, Motion.medium)
        : const Duration(milliseconds: 950);
    _replayEntrance();
  }

  /// 起名后建一个空歌单。新歌单按最近修改排在最前，留在网格里等用户点开。
  Future<void> _createPlaylist(
    PlaylistAuthoring catalog,
    LibrarySource source,
  ) async {
    final name = await askPlaylistName(context);
    if (name == null || !mounted) return;
    try {
      await catalog.createPlaylist(source, name);
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }

  /// 歌单新建或加歌后重读列表，不动滚动位置。
  void _playlistsChanged() {
    if (mounted) setState(() => _listing = _load());
  }

  void _selectSource(int i) {
    if (i == _source) return;
    setState(() {
      _source = i;
      _preferredSource = _sources[i].id;
      _memory?.write('catalog/source', _preferredSource);
      _listing = _load();
    });
    _reset();
  }

  void _selectView(int i) {
    if (i == _view) return;
    setState(() {
      _view = i;
      _memory?.write('catalog/view', i);
      _listing = _load();
    });
    _reset();
  }

  double _ruleHeight = 0;

  void _jump(String letter, {required bool animate}) {
    final target = _listing.offsets[letter];
    if (target == null || !_scroll.hasClients) return;
    final y = (target + _ruleHeight).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if (animate && !Motion.reduced(context)) {
      _scroll.animateTo(
        y,
        duration: const Duration(milliseconds: 460),
        curve: Motion.emphasized,
      );
    } else {
      _scroll.jumpTo(y);
    }
  }

  @override
  void dispose() {
    playlistAuthoringOf(
      widget.catalog,
    )?.playlistChanges.removeListener(_playlistsChanged);
    _search.dispose();
    _searchOpen.dispose();
    _warm?.cancel();
    _revealMotion.dispose();
    _position.dispose();
    _frost.dispose();
    _letter.dispose();
    _railHide?.cancel();
    _railShown.dispose();
    _entrance.dispose();
    _sortMotion.dispose();
    super.dispose();
  }

  /// 返回手势先收起页内搜索；专门为搜索打开的页面照常返回。
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _searchOpen,
    builder: (context, searching, page) => PopScope(
      canPop: !searching || widget.focusSearch,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _toggleSearch();
      },
      child: page!,
    ),
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final player = PlayerScope.of(context);
    final sources = _sources;
    _position.restore(
      context,
      '${_browseKey(_scope)}/${Uri.encodeComponent(_search.text.trim())}',
      persist: _terms.isEmpty,
    );
    final remote = ConnectedDevice.of(context).controller;
    final showFilters = _view != _bands && _applied.filtered;
    final baseExtent =
        pad.top +
        _bar +
        (sources.length > 1 ? _sourceRow : 0) +
        (showFilters ? 40 : 0);
    final remoteToggle =
        sources[_source].kind == SourceKind.pc &&
        RemoteModeToggle.available(context);

    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: FrostedHeaderDelegate(
                extent: baseExtent,
                grow: _reveal,
                growExtent: SearchRevealRow.extent,
                frost: _frost,
                child: Padding(
                  padding: EdgeInsets.only(top: pad.top),
                  child: Column(
                    children: [
                      SizedBox(
                        height: _bar,
                        child: Row(
                          children: [
                            const SizedBox(width: 4),
                            // 标签占满按钮左侧的空间，放不下时横向滑动。
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: MorphTabs(
                                  labels: [
                                    for (final tab in _tabs)
                                      tab.label(context.l10n),
                                  ],
                                  index: _tabs.indexWhere(
                                    (tab) => tab.view == _view,
                                  ),
                                  onChanged: (i) => _selectView(_tabs[i].view!),
                                  gap: 16,
                                ),
                              ),
                            ),
                            if (_view != _bands)
                              LibraryBrowseButton(
                                options: _applied,
                                sorted: _applied.sort != _sorts.first,
                                onTap: _browse,
                              ),
                            SearchToggleButton(
                              open: _searchOpen,
                              onTap: _toggleSearch,
                              searchLabel: context.l10n.searchLibrary,
                              closeLabel: context.l10n.cancel,
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                      SearchRevealRow(
                        animation: _reveal,
                        child: EchoSearchField(
                          controller: _search,
                          hint: _view == _bands
                              ? context.l10n.bandSearch
                              : context.l10n.searchWithin(
                                  _tabs
                                      .firstWhere((tab) => tab.view == _view)
                                      .label(context.l10n),
                                ),
                          onChanged: _queryChanged,
                          autofocus: true,
                        ),
                      ),
                      if (sources.length > 1)
                        SizedBox(
                          height: _sourceRow,
                          child: Row(
                            children: [
                              // 首项文字与上面标签的文字左对齐。
                              const SizedBox(width: 12 - TextSwitch.inset),
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextSwitch(
                                    segments: [
                                      for (final s in sources)
                                        (
                                          s.displayName(context.l10n),
                                          _grouped(s.trackCount),
                                        ),
                                    ],
                                    index: _source,
                                    onChanged: _selectSource,
                                    height: _sourceRow,
                                  ),
                                ),
                              ),
                              // 浏览电脑曲库时切换「手机播放 / 遥控电脑」。
                              AnimatedSwitcher(
                                duration: Motion.of(context, Motion.medium),
                                child: remoteToggle
                                    ? const RemoteModeToggle()
                                    : const SizedBox.shrink(),
                              ),
                              const SizedBox(width: 16),
                            ],
                          ),
                        ),
                      if (showFilters)
                        SizedBox(
                          height: 40,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: FilteredResultSummary(
                              status: _view == _playlists
                                  ? '${context.l10n.playlists} · ${_listing.playlists.length}'
                                  : context.l10n.trackCount(
                                      _listing.tracks.length,
                                    ),
                              options: _applied,
                              clear: () => _apply(_applied.withoutFilters()),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SortGhosts.sliver(motion: _sortMotion),
            if (EchoColors.of(context).springChime)
              SliverToBoxAdapter(
                child: SpringRule(switch (_view) {
                  0 => 'sing-along',
                  1 => 'snapshots',
                  2 || _bands => 'encore',
                  _playlists => 'branch',
                  _ => 'parade',
                }),
              ),
            if (_view == _folders &&
                sources[_source].kind == SourceKind.device &&
                remote != null)
              PcLibraryFolders(remote: remote, query: _search.text.trim()),
            ..._content(player),
            SliverToBoxAdapter(child: SizedBox(height: pad.bottom + 12)),
          ],
        ),
        // 索引条跟着页头的实际高度走，展开动画时只重建这一个定位。
        AnimatedBuilder(
          animation: _reveal,
          builder: (context, rail) => Positioned(
            right: 2,
            top:
                baseExtent +
                SearchRevealRow.extent * _reveal.value.clamp(0.0, 1.0) +
                14,
            child: rail!,
          ),
          child: ValueListenableBuilder<bool>(
            valueListenable: _railShown,
            builder: (context, shown, child) {
              final visible = shown && _showIndex;
              return IgnorePointer(
                ignoring: !visible,
                child: AnimatedSlide(
                  offset: Offset(visible ? 0 : .4, 0),
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.emphasized,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: Motion.of(context, Motion.medium),
                    // 隐藏时字母的换色动画不跑帧，再出现时直接是最终状态。
                    child: TickerMode(enabled: visible, child: child!),
                  ),
                ),
              );
            },
            // 不加底板：字母贴着右边缘，落在「更多」按钮右侧的空白里。
            child: AlphaIndex(
              available: _listing.letters,
              descending: _applied.descending,
              current: _letter,
              onSelect: _jump,
            ),
          ),
        ),
        if (_view == 0 && _listing.tracks.isNotEmpty)
          ValueListenableBuilder<bool>(
            valueListenable: _searchOpen,
            builder: (context, searching, _) => Positioned(
              right: 14,
              bottom: pad.bottom + 12,
              child: ListJumpButtons(
                scroll: _scroll,
                list: _trackList,
                itemExtent: TrackTile.extent,
                current: switch (player.track) {
                  final track? => switch (_listing.tracks.indexOf(track)) {
                    -1 => null,
                    final i => i,
                  },
                  null => null,
                },
                topInset: baseExtent + (searching ? SearchRevealRow.extent : 0),
                bottomInset: pad.bottom,
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _content(PlayerController player) {
    if (_view == _bands) {
      final source = _sources[_source];
      return [
        BandBrowser(
          key: ValueKey(source.id),
          controller: _scroll,
          tracks: widget.catalog.tracksOf(source),
          scope: source.displayName(context.l10n),
          query: _search.text.trim(),
          onClear: () {
            _search.clear();
            _queryChanged('');
          },
          onArtist: (context, name) => openArtistNamed(
            context,
            catalog: widget.catalog,
            source: source,
            name: name,
          ),
          onOpen: (row) => openArtist(
            context,
            catalog: widget.catalog,
            source: source,
            fromBand: true,
            artist: ArtistSummary(
              BrowseGroup(row.band.name)..tracks.addAll(row.tracks),
            ),
          ),
        ),
      ];
    }
    if (_view == _playlists) {
      if (_listing.playlists.isEmpty &&
          (_terms.isNotEmpty || _applied.filtered)) {
        return [_noMatches().sliver()];
      }
      final source = _sources[_source];
      final authoring = playlistAuthoringOf(widget.catalog);
      return [
        PlaylistsGrid(
          playlists: _listing.playlists,
          entrance: _entrance,
          sortMotion: _sortMotion,
          nowPlaying: (list) => list.tracks.contains(player.track),
          onOpen: (list, tag) => openPlaylist(
            context,
            playlist: list,
            source: source,
            catalog: widget.catalog,
            heroTag: tag,
          ),
          onHold: (list) =>
              authoring == null || !authoring.canEdit(source, list)
              ? null
              : () {
                  EchoHaptics.selectionClick(context);
                  showCatalogPlaylistActions(
                    context,
                    catalog: widget.catalog,
                    authoring: authoring,
                    source: source,
                    playlist: list,
                    inPage: false,
                  );
                },
          onCreate: authoring != null && authoring.canCreatePlaylist(source)
              ? () => _createPlaylist(authoring, source)
              : null,
        ),
      ];
    }
    final tracks = _listing.tracks;
    if (tracks.isEmpty) {
      return [
        if (_terms.isNotEmpty || _applied.filtered)
          _noMatches().sliver()
        else
          EchoEmptyState(
            icon: Icons.library_music_outlined,
            title: context.l10n.emptyHereTitle,
          ).sliver(),
      ];
    }
    switch (_view) {
      case 0:
        return [
          SliverFixedExtentList.builder(
            key: _trackList,
            itemExtent: TrackTile.extent,
            itemCount: tracks.length,
            itemBuilder: (context, i) {
              final track = tracks[i];
              return ListEntrance(
                controller: _entrance,
                index: i,
                child: SortSlot(
                  motion: _sortMotion,
                  id: track,
                  child: TrackTile(
                    track: track,
                    isCurrent: player.track == track,
                    playing: player.playing,
                    rightPadding: 8,
                    onTap: () => playFromLibrary(
                      context,
                      _sources[_source].kind,
                      track,
                      tracks,
                    ),
                    onMore: () => showTrackMenu(
                      context,
                      track: track,
                      source: _sources[_source],
                      catalog: widget.catalog,
                      onPlaylist: catalogPlaylistAdder(
                        context,
                        catalog: widget.catalog,
                        source: _sources[_source],
                        track: track,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ];
      case 1:
        final groups = _listing.groups;
        return [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            sliver: artworkGrid(
              mainAxisSpacing: 16,
              crossAxisSpacing: 10,
              childAspectRatio: .7,
              captionHeight: AlbumTile.captionHeight(context),
              delegate: SliverChildBuilderDelegate(
                (context, i) => ListEntrance(
                  controller: _entrance,
                  index: i,
                  child: SortSlot(
                    motion: _sortMotion,
                    id: groups[i].album,
                    child: AlbumTile(
                      album: groups[i].album,
                      heroTag: ('album-grid', groups[i].album),
                      onLongPress: () => showAlbumActions(
                        context,
                        catalog: widget.catalog,
                        source: _sources[_source],
                        album: groups[i].album,
                      ),
                      onTap: () => openAlbum(
                        context,
                        catalog: widget.catalog,
                        source: _sources[_source],
                        album: groups[i].album,
                        heroTag: ('album-grid', groups[i].album),
                      ),
                    ),
                  ),
                ),
                childCount: groups.length,
              ),
            ),
          ),
        ];
      case 2:
        final artists = _listing.artists;
        final spotlight = _listing.spotlight;
        final current = player.track?.artist;
        return [
          if (spotlight != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              sliver: SliverToBoxAdapter(
                child: ListEntrance(
                  controller: _entrance,
                  index: 0,
                  child: ArtistSpotlight(
                    artist: spotlight,
                    onOpen: () => openArtist(
                      context,
                      catalog: widget.catalog,
                      source: _sources[_source],
                      artist: spotlight,
                    ),
                    onPlay: () => playFromLibrary(
                      context,
                      _sources[_source].kind,
                      spotlight.tracks.first,
                      spotlight.tracks,
                    ),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 18, 14, 0),
            sliver: artworkGrid(
              mainAxisSpacing: 18,
              crossAxisSpacing: 8,
              childAspectRatio: .75,
              captionHeight: ArtistTile.captionHeight(context),
              delegate: SliverChildBuilderDelegate(
                (context, i) => ListEntrance(
                  controller: _entrance,
                  index: i + 1,
                  child: SortSlot(
                    motion: _sortMotion,
                    id: artists[i].group.name,
                    child: ArtistTile(
                      artist: artists[i],
                      nowPlaying: artists[i].group.name == current,
                      playing: player.playing,
                      heroTag: ('artist-grid', artists[i].group.name),
                      onTap: () => openArtist(
                        context,
                        catalog: widget.catalog,
                        source: _sources[_source],
                        artist: artists[i],
                        heroTag: ('artist-grid', artists[i].group.name),
                      ),
                    ),
                  ),
                ),
                childCount: artists.length,
              ),
            ),
          ),
        ];
      default:
        final groups = _listing.groups;
        return [
          SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final group = groups[i];
              final name = group.name.isNotEmpty
                  ? group.name
                  : _view == _genres
                  ? context.l10n.libraryUnknownGenre
                  : context.l10n.unknown;
              return SortSlot(
                motion: _sortMotion,
                id: group.name,
                child: ListTile(
                  leading: Icon(switch (_view) {
                    2 => Icons.person_outline_rounded,
                    _genres => Icons.sell_outlined,
                    _ => Icons.folder_outlined,
                  }),
                  title: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    context.l10n.trackCountAndDuration(
                      context.l10n.trackCount(group.tracks.length),
                      formatSpan(group.duration, context.l10n),
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => openTrackSearch(
                    context,
                    name,
                    group.tracks,
                    _sources[_source],
                  ),
                ),
              );
            },
          ),
        ];
    }
  }
}
