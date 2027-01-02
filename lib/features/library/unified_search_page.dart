import 'dart:async';

import '../../design/remembered_scroll.dart';
import '../../design/page_loader.dart';

import '../../design/page_memory.dart';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/empty_state.dart';
import '../../design/search_field.dart';
import '../../design/toast.dart';
import '../../design/stagger.dart';
import '../../design/motion.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../cloud/cloud_track.dart';
import '../connect/connected_device.dart';
import '../connect/pc_catalog_page.dart';
import '../connect/pc_catalog_playback.dart';
import '../connect/pc_stream_track.dart';
import '../connect/remote_controller.dart';
import '../navidrome/navidrome_page.dart';
import '../navidrome/navidrome_track.dart';
import '../player/player_controller.dart';
import '../plugins/plugin_controller.dart';
import '../plugins/plugin_sources_page.dart';
import '../search/global_search.dart';
import 'album_page.dart';
import 'device_album_catalog.dart';
import 'device_artist.dart';
import 'device_library_page.dart';
import 'device_track.dart';
import 'library_page_window.dart';
import 'track.dart';
import 'track_search.dart';

part 'unified_search_results.dart';
part 'unified_search_sources.dart';
part 'unified_search_cloud.dart';

class UnifiedSearchPage extends StatefulWidget {
  const UnifiedSearchPage({
    super.key,
    required this.library,
    this.memoryKey = 'library-search',
    this.initialQuery,
  });
  final String memoryKey;

  /// 从分类内搜索扩展到整个曲库时，沿用输入并清除先前的来源和分类限制。
  final String? initialQuery;
  final LocalMusicLibrary library;

  @override
  State<UnifiedSearchPage> createState() => _SearchState();
}

enum _Category { all, tracks, lyrics, albums, artists, playlists, moments }

enum _Scope { all, local, computer }

final _browsePlugins = Object();

class _SearchState extends State<UnifiedSearchPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _categoryScroll = ScrollController();
  final _position = RememberedScroll();
  ScrollController get _scroll => _position.controller;
  late final _memory = PageMemory.maybeOf(context);
  String get _key => widget.memoryKey;
  String? _rememberedSource;
  bool _restored = false;

  String _sourceKey(Object source) => switch (source) {
    _Scope.computer => 'computer:${_session?.currentDevice?.id ?? ''}',
    final _Scope scope => scope.name,
    final CloudSource source => 'cloud:${source.id}',
    final String id => 'plugin:$id',
    _ => 'all',
  };

  String? _sectionKey(Object key) {
    final kind = switch (key) {
      final _Category category => 'local/${category.name}',
      (final CompanionSession session, final LinkCatalogKind kind) =>
        'pc/${session.currentDevice?.id ?? ''}/${kind.name}',
      (final String id, final String version) => 'plugin/$id/$version',
      (final CloudSource source, final NavidromeView view) =>
        'cloud/${source.id}/${view.name}',
      _ => null,
    };
    if (kind == null) return null;
    return '$_key/${Uri.encodeComponent(_query)}/$kind/count';
  }

  late var _albumCatalog = DeviceAlbumCatalog(widget.library);
  final _sections = <Object, _SearchSection>{};
  var _category = _Category.all;
  Object _source = _Scope.all;
  var _query = '';
  var _draft = '';
  RegExp? _matches;
  List<String> _recent = const [];
  Timer? _debounce;
  var _localAbort = Completer<void>();
  Future<void>? _pendingIndex;
  bool _indexingLyrics = false;

  Future<void> _finishLyricSearch(Future<void> source) async {
    if (_indexingLyrics || source != _localAbort.future || !mounted) return;
    setState(() => _indexingLyrics = true);
    final ready = _pendingIndex ??= widget.library.awaitLyricIndex();
    var completed = false;
    try {
      await ready;
      completed = true;
    } on Exception {
      // Keep already indexed results available on older or disconnected hosts.
    } finally {
      if (identical(_pendingIndex, ready)) _pendingIndex = null;
      if (mounted && source == _localAbort.future) {
        setState(() {
          _indexingLyrics = false;
          if (completed) _sections.remove(_Category.lyrics);
        });
      }
    }
  }

  var _pcAbort = Completer<void>();
  RemoteController? _remote;
  CompanionSession? _session;
  PluginController? _plugins;
  List<CloudSource> _cloudSources = const [];
  int _playRequest = 0;
  int _historyRevision = 0;
  bool _pluginPlaying = false;

  /// 换来源或分类时结果区淡入一次；数到第几次切换，动画只播差的那一段。
  Object? _view;
  int _viewTurn = 0;

  @override
  void initState() {
    super.initState();
    final query =
        widget.initialQuery ?? _memory?.read<String>('$_key/query') ?? '';
    if (widget.initialQuery != null) {
      _memory?.write('$_key/query', query);
      _memory?.write('$_key/source', null);
      _memory?.write('$_key/category', null);
    }
    _input.text = query;
    _restored = query.isNotEmpty;
    _query = _draft = query;
    _matches = _queryPattern(query);
    _category =
        _memory?.choice('$_key/category', _Category.values) ?? _category;
    if (_category == _Category.lyrics && !widget.library.supportsLyricSearch) {
      _category = _Category.all;
    }
    _rememberedSource = _memory?.read<String>('$_key/source');
    _input.addListener(_inputChanged);
    unawaited(_changeHistory());
    unawaited(_loadCloudSources());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final remote = ConnectedDevice.of(context).controller;
    if (!identical(remote, _remote)) {
      _remote?.removeListener(_deviceChanged);
      _remote = remote;
      _remote?.addListener(_deviceChanged);
    }
    _updateSession();
    final plugins = PluginScope.maybeOf(context);
    if (!identical(_plugins, plugins)) {
      _plugins = plugins;
      _sections.removeWhere((key, _) => key is (String, String));
    }
    _restoreSource();
    if (_source case final String id
        when plugins?.find(id)?.providesSource != true) {
      _source = _Scope.all;
    }
    _sections.removeWhere((key, _) {
      if (key case (final String id, final String version)) {
        final plugin = plugins?.find(id);
        return plugin?.providesSource != true || plugin?.version != version;
      }
      return false;
    });
  }

  @override
  void didUpdateWidget(UnifiedSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.library, oldWidget.library)) {
      _albumCatalog = DeviceAlbumCatalog(widget.library);
      if (_category == _Category.lyrics &&
          !widget.library.supportsLyricSearch) {
        _category = _Category.all;
      }
      _resetSearch();
    }
  }

  bool _updateSession() {
    final next = _remote?.companion;
    if (identical(_session, next)) return false;
    _session = next;
    if (_source == _Scope.computer) _source = _Scope.all;
    _restoreSource();
    _pcAbort.complete();
    _pcAbort = Completer<void>();
    _sections.removeWhere(
      (key, _) => key is (CompanionSession, LinkCatalogKind),
    );
    _playRequest++;
    return true;
  }

  void _updateCloudSources(List<CloudSource> sources) {
    setState(() {
      _cloudSources = sources;
      _restoreSource();
    });
  }

  void _restoreSource() {
    final saved = _rememberedSource;
    if (saved == 'local') _source = _Scope.local;
    if (saved != null &&
        _session?.currentDevice?.id != null &&
        saved == _sourceKey(_Scope.computer)) {
      _source = _Scope.computer;
    }
    if (saved != null && saved.startsWith('plugin:')) {
      final id = saved.substring('plugin:'.length);
      if (_plugins?.sources.any((plugin) => plugin.id == id) == true) {
        _source = id;
      }
    }
    for (final source in _cloudSources) {
      if (saved == _sourceKey(source)) {
        _source = source;
        if (!_cloudCategories(source).containsKey(_category) &&
            _category != _Category.all) {
          _category = _Category.all;
        }
        break;
      }
    }
  }

  void _deviceChanged() {
    if (_updateSession()) setState(() {});
  }

  void _resetSearch() {
    _indexingLyrics = false;
    _sections.clear();
    _localAbort.complete();
    _localAbort = Completer<void>();
    _pcAbort.complete();
    _pcAbort = Completer<void>();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _localAbort.complete();
    _pcAbort.complete();
    _remote?.removeListener(_deviceChanged);
    _input.dispose();
    _focus.dispose();
    _categoryScroll.dispose();
    _position.dispose();
    super.dispose();
  }

  void _inputChanged() {
    final value = _input.value;
    final term = value.text.trim();
    final composing =
        value.isComposingRangeValid && !value.composing.isCollapsed;
    if (!composing && term == _draft) return;
    _draft = composing ? _query : term;
    _playRequest++;
    _debounce?.cancel();
    if (composing || term == _query) return;
    if (term.isEmpty) {
      _commit('');
    } else {
      final delay = switch (_source) {
        String() => 350,
        CloudSource() => 250,
        _Scope.all when _cloudSources.isNotEmpty => 250,
        _ => 100,
      };
      _debounce = Timer(Duration(milliseconds: delay), () => _commit(term));
    }
  }

  void _commit(String term) {
    _debounce?.cancel();
    if (term == _query) return;
    _memory?.write('$_key/query', term);
    setState(() {
      _resetSearch();
      _query = _draft = term;
      _matches = _queryPattern(term);
    });
  }

  RegExp? _queryPattern(String term) {
    final terms = [...searchTerms(term)]
      ..sort((a, b) => b.length.compareTo(a.length));
    return terms.isEmpty
        ? null
        : RegExp(
            terms.map(RegExp.escape).join('|'),
            caseSensitive: false,
            unicode: true,
          );
  }

  Future<void> _changeHistory({
    String? record,
    String? remove,
    bool clear = false,
  }) async {
    final revision = ++_historyRevision;
    const tools = LocalLibraryTools();
    try {
      final recent = await tools.searchHistory(
        record: record,
        remove: remove,
        clear: clear,
      );
      if (mounted && revision == _historyRevision) {
        setState(() => _recent = recent);
      }
    } on Exception {
      if (mounted && (remove != null || clear)) {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    }
  }

  void _submit(String value) {
    final term = value.trim();
    _commit(term);
    _focus.unfocus();
    if (term.isNotEmpty) unawaited(_changeHistory(record: term));
  }

  void _useRecent(String term) {
    _input.value = TextEditingValue(
      text: term,
      selection: TextSelection.collapsed(offset: term.length),
    );
    _submit(term);
  }

  void _selectCategory(_Category next) {
    if (_category == next) return;
    final value = _input.value;
    if (!value.isComposingRangeValid || value.composing.isCollapsed) {
      _commit(value.text.trim());
    }
    _playRequest++;
    _memory?.write('$_key/category', next.name);
    setState(() => _category = next);
    if (next == _Category.all && _categoryScroll.hasClients) {
      _categoryScroll.jumpTo(0);
    }
  }

  void _selectSource(Object source) {
    if (_source == source) return;
    final value = _input.value;
    if (!value.isComposingRangeValid || value.composing.isCollapsed) {
      _commit(value.text.trim());
    }
    _rememberedSource = _sourceKey(source);
    _memory?.write('$_key/source', _rememberedSource);
    _playRequest++;
    setState(() {
      _source = source;
      if (source == _Scope.computer &&
          (_category == _Category.moments || _category == _Category.lyrics)) {
        _category = _Category.all;
      }
      if (source is CloudSource &&
          _category != _Category.all &&
          !_cloudCategories(source).containsKey(_category)) {
        _category = _Category.all;
      }
    });
  }

  _SearchSection _section(Object key, _LoadWindow load) =>
      _sections.putIfAbsent(key, () {
        final section = _SearchSection(key, load);
        if (_sectionKey(key) case final memoryKey?) {
          section.restoreCount = (_memory?.read<num>(memoryKey) ?? 0)
              .toInt()
              .clamp(0, 5000);
          section.expanded = section.restoreCount > _previewSize;
        }
        unawaited(Future<void>.microtask(() => _load(section)));
        return section;
      });

  Future<void> _load(_SearchSection section, {bool more = false}) async {
    if (!mounted || !identical(_sections[section.key], section)) return;
    final cursor = more ? section.next : 0;
    if (cursor == null) return;
    final limit = !more
        ? _previewSize
        : cursor == _previewSize
        ? _pageSize - _previewSize
        : _pageSize;
    try {
      final window = await section.load(cursor, limit);
      if (!mounted || !identical(_sections[section.key], section)) return;
      final next = window.next;
      final before = section.length;
      setState(() {
        // 追加的一页淡入，打开页面时恢复的行直接显示。
        if (more && before >= section.restoreCount) section.reveal.mark(before);
        section.next = next != null && next > cursor ? next : null;
        section.append(window.rows, cursor, limit);
        section.loading =
            section.length > before &&
            section.length < section.restoreCount &&
            section.next != null;
      });
      if (section.loading) {
        await _load(section, more: true);
      } else if (_sectionKey(section.key) case final memoryKey?
          when section.expanded) {
        _memory?.write(memoryKey, section.length);
      }
    } on Object {
      if (!mounted || !identical(_sections[section.key], section)) return;
      setState(() {
        section.loading = false;
        section.failed = true;
      });
    }
  }

  Widget _sectionTile(BuildContext context, _SearchSection section, int index) {
    final l = context.l10n;
    final _SearchRow row;
    if (section.local) {
      final range = section.ranges[section.rangeAt(index)];
      final pages = section.pages;
      final batch = pages[range.start];
      if (batch == null) {
        if (pages.failed(range.start)) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => pages.retry(range.start)),
              child: Text(l.retry),
            ),
          );
        }
        pages.request(
          range.start,
          active: () => mounted && identical(_sections[section.key], section),
          changed: () => setState(() {}),
          read: () async {
            final result = await section.load(range.cursor, range.limit);
            if (result.rows.length != range.length) {
              if (mounted && identical(_sections[section.key], section)) {
                setState(() => _sections.remove(section.key));
              }
            }
            return result.rows;
          },
        );
        return const SizedBox(height: 72);
      }
      row = batch[index - range.start];
    } else {
      row = section.rows[index];
    }
    return section.reveal.wrap(index, _resultTile(context, row));
  }

  void _more(_SearchSection section) {
    if (section.loading || !identical(_sections[section.key], section)) return;
    final reveal = !section.expanded && section.length > _previewSize;
    setState(() {
      if (reveal) section.reveal.mark(_previewSize);
      section.expanded = true;
      if (!reveal) {
        section.failed = false;
        section.loading = true;
      }
    });
    if (!reveal) unawaited(_load(section, more: section.next != null));
  }

  void _retry(_SearchSection section) {
    setState(() {
      section.failed = false;
      section.loading = true;
    });
    unawaited(_load(section, more: section.next != null));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final view = (_source, _category, widget.library);
    if (view != _view) {
      if (_view != null) _viewTurn++;
      _view = view;
    }
    final global = GlobalSearchScope.maybeOf(context)?.sections;
    final plugins = _plugins?.sources.toList() ?? const <InstalledPlugin>[];
    final selected = plugins
        .where((plugin) => plugin.id == _source)
        .firstOrNull;
    final scope = switch (_source) {
      String() when selected == null => _Scope.all,
      _Scope.local when _session == null && _cloudSources.isEmpty => _Scope.all,
      _ => _source,
    };
    final cloudCategories = scope is CloudSource
        ? _cloudCategories(scope)
        : null;
    final categories =
        <_Category, String>{
          _Category.all: l.all,
          _Category.tracks: l.tracks,
          _Category.albums: l.albums,
          _Category.artists: l.libraryArtists,
          _Category.playlists: l.playlists,
          if (scope != _Scope.computer && widget.library.supportsLyricSearch)
            _Category.lyrics: l.lyrics,
          if (scope != _Scope.computer) _Category.moments: l.libraryMoments,
        }..removeWhere(
          (category, _) =>
              cloudCategories != null &&
              category != _Category.all &&
              !cloudCategories.containsKey(category),
        );
    final sources = <Object, String>{
      _Scope.all: _cloudSources.isNotEmpty
          ? l.searchAllMusicSources
          : _session == null
          ? l.local
          : l.searchLocalAndComputer,
      if (_session != null || _cloudSources.isNotEmpty) _Scope.local: l.local,
      if (_session case final pc?) ...{
        _Scope.computer: pc.currentDevice?.name ?? l.computer,
      },
      for (final source in _cloudSources) source: _cloudLabel(source),
      for (final plugin in plugins) plugin.id: plugin.name,
    };
    final groups = _query.isEmpty
        ? const <_SearchGroup>[]
        : _groups(scope, selected);
    final shortcuts =
        scope == _Scope.all && _category == _Category.all && _query.isNotEmpty
        ? global?.slivers(context, _query) ?? const <Widget>[]
        : const <Widget>[];
    final buildingLyrics = _category == _Category.lyrics && _indexingLyrics;
    final loading =
        buildingLyrics || groups.any((group) => group.section.loading);
    _position.restore(
      context,
      '$_key/${Uri.encodeComponent(_query)}/${Uri.encodeComponent(_sourceKey(scope))}/${_category.name}',
      ready: !loading && groups.every((group) => !group.section.failed),
    );
    final hasResults =
        shortcuts.isNotEmpty || groups.any((group) => group.section.hasContent);
    final categoryLabel = selected == null && _category != _Category.all
        ? categories[_category]
        : null;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsetsDirectional.only(end: 16),
          child: EchoSearchField(
            controller: _input,
            focusNode: _focus,
            hint: selected != null
                ? l.pluginSourceSearchHint
                : _category != _Category.all
                ? l.searchWithin(categories[_category] ?? l.library)
                : scope != _Scope.all
                ? l.searchWithin(sources[scope] ?? l.library)
                : global != null
                ? l.globalSearchHint
                : l.libraryUnifiedSearch,
            autofocus: !_restored,
            onSubmitted: _submit,
            maxLength: 256,
          ),
        ),
      ),
      body: Column(
        children: [
          if (sources.length > 1 || _plugins?.scriptsAvailable == true)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
                child: PopupMenuButton<Object>(
                  tooltip: l.sources,
                  initialValue: scope,
                  onSelected: (value) {
                    if (value == _browsePlugins) {
                      openPluginSources(context);
                    } else {
                      _selectSource(value);
                    }
                  },
                  itemBuilder: (_) => [
                    for (final entry in sources.entries)
                      PopupMenuItem(value: entry.key, child: Text(entry.value)),
                    if (_plugins?.scriptsAvailable == true)
                      PopupMenuItem(
                        value: _browsePlugins,
                        child: Text(l.pluginSources),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.storage_rounded, size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            sources[scope]!,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (selected == null)
            SingleChildScrollView(
              controller: _categoryScroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final entry in categories.entries)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(
                        label: Text(entry.value),
                        selected: _category == entry.key,
                        onSelected: (_) => _selectCategory(entry.key),
                      ),
                    ),
                ],
              ),
            ),
          SizedBox(
            height: 2,
            child: Swap(
              duration: Motion.fast,
              child: loading
                  ? LinearProgressIndicator(
                      key: const ValueKey('busy'),
                      semanticsLabel: l.searching,
                    )
                  : const SizedBox.expand(key: ValueKey('idle')),
            ),
          ),
          Expanded(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _viewTurn.toDouble()),
              duration: Motion.of(context, Motion.medium),
              curve: Motion.emphasized,
              builder: (context, turn, child) {
                final t = (1 - (_viewTurn - turn)).clamp(0.0, 1.0);
                return Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, 10 * (1 - t)),
                    child: child,
                  ),
                );
              },
              child: CustomScrollView(
                key: ValueKey((_query, widget.library)),
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (_query.isEmpty && _recent.isNotEmpty)
                    ..._historySlivers(context),
                  ...shortcuts,
                  if (buildingLyrics)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        child: Text(
                          l.lyricIndexing,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  if (_query.isNotEmpty && !loading && !hasResults)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EchoEmptyState(
                        dense: true,
                        title: categoryLabel == null
                            ? l.libraryNoEntries
                            : l.searchNoMatchesInCategory(
                                _query,
                                categoryLabel,
                              ),
                        detail: categoryLabel == null
                            ? l.searchNoResultsDetail
                            : null,
                        action: categoryLabel == null
                            ? l.clearSearch
                            : l.searchAllCategories,
                        onAction: () {
                          if (categoryLabel != null) {
                            _selectCategory(_Category.all);
                          } else {
                            _input.clear();
                            _focus.requestFocus();
                          }
                        },
                      ),
                    ),
                  for (final group in groups)
                    if (group.section.hasContent)
                      _groupSliver(
                        context,
                        group,
                        standalone: groups.length == 1,
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
