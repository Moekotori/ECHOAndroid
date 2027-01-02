import 'dart:async';
import 'dart:math' as math;

import '../../design/echo_haptics.dart';
import '../../design/sort_motion.dart';
import '../../design/remembered_scroll.dart';
import '../../design/page_loader.dart';

import '../../design/page_memory.dart';
import '../../design/page_activity.dart';
import '../../design/page_surface.dart';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';

import '../../design/action_sheet.dart';
import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/empty_state.dart';
import '../../design/frosted_header.dart';
import '../../design/icon_button.dart';
import '../../design/morph_tabs.dart';
import '../../design/presence.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/search_reveal.dart';
import '../../design/select_mark.dart';
import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../artist_info/artist_about.dart';
import '../artist_info/artist_portrait.dart';
import '../bands/band_browser.dart';
import '../connect/connected_device.dart';
import '../connect/link_song_actions.dart';
import '../player/player_controller.dart';
import '../player/player_selector.dart';
import '../settings/settings_controller.dart';
import 'album_page.dart';
import 'album_actions.dart';
import 'album_tile.dart';
import 'device_album_catalog.dart';
import 'device_folders_page.dart';
import 'device_playlist_actions.dart';
import 'device_playlist_order_page.dart';
import 'device_song_scrollbar.dart';
import 'device_song_window.dart';
import 'device_track_selection.dart';
import 'device_track.dart';
import 'folder_heading.dart';
import 'pc_library_folders.dart';
import 'playlist_action_sheet.dart';
import 'playlist_history.dart';
import 'playlist_organization.dart';
import 'device_playlist_picker.dart';
import 'playlist_cover.dart';
import 'collection_shortcut.dart';
import 'nfc_music_host.dart';
import 'playlist_track_picker.dart';
import 'library_browse.dart';
import 'library_browse_sheet.dart';
import 'library_page_window.dart';
import 'library_refresh.dart';
import 'scan_status.dart';
import 'scan_access_prompt.dart';
import 'library_tabs.dart';
import 'list_jump.dart';
import 'track.dart';
import 'track_menu.dart';
import 'share_device_audio.dart';
import 'track_tile.dart';
import 'library_organize_actions.dart';
import 'library_care_page.dart';
import 'playlist_subscription_page.dart';
import 'library_tag_batch.dart';
import 'library_repair_page.dart';
import 'hidden_tracks_page.dart';
import 'device_artist.dart';
import 'smart_playlist_page.dart';
import 'unified_search_page.dart';
import '../../design/echo_dialog.dart';

/// 本机分组详情的页面记忆键，与 [restoreDeviceLibraryRoute] 对应。
RouteSettings deviceCollectionSettings(
  LocalCollectionParent parent,
  LocalCollectionEntry entry, {
  List<String>? bandNames,
}) => RouteSettings(
  name: 'memory/local-collection',
  arguments: {
    'parent': parent.name,
    'id': entry.id,
    'title': entry.title,
    'subtitle': entry.subtitle,
    'count': entry.count,
    'coverId': entry.coverId,
    'editable': entry.editable,
    'folder': entry.folder,
    'pinned': entry.pinned,
    'bandNames': ?bandNames,
  },
);

Route<void>? restoreDeviceLibraryRoute(
  LocalMusicLibrary library,
  RouteSettings settings,
) {
  if (settings case RouteSettings(
    name: 'memory/local-collection',
    arguments: {
      'parent': final String parent,
      'id': final String id,
      'title': final String title,
      'subtitle': final String subtitle,
      'count': final int count,
      'coverId': final String? coverId,
      'editable': final bool editable,
    },
  )) {
    final kind = LocalCollectionParent.values
        .where((kind) => kind.name == parent)
        .firstOrNull;
    if (kind == LocalCollectionParent.artist && id.isNotEmpty) {
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => DeviceArtistLoader(
          library: library,
          bandNames: ((settings.arguments as Map)['bandNames'] as List?)
              ?.cast<String>(),
          entry: LocalCollectionEntry.fromMap({
            'id': id,
            'title': title,
            'subtitle': subtitle,
            'count': count,
            'coverId': coverId,
            'editable': editable,
            'folder': (settings.arguments as Map)['folder'],
            'pinned': (settings.arguments as Map)['pinned'],
          }),
        ),
      );
    }
    if (kind != null && id.isNotEmpty) {
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => DeviceLibraryPage(
          library: library,
          parent: kind,
          entry: LocalCollectionEntry.fromMap({
            'id': id,
            'title': title,
            'subtitle': subtitle,
            'count': count,
            'coverId': coverId,
            'editable': editable,
            'folder': (settings.arguments as Map)['folder'],
            'pinned': (settings.arguments as Map)['pinned'],
          }),
        ),
      );
    }
  }
  return null;
}

class _SongPlaceholder extends StatelessWidget {
  const _SongPlaceholder();

  @override
  Widget build(BuildContext context) {
    final color = EchoColors.of(context).line;
    Widget block(double width, double height, double radius) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            block(56, 56, 10),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  block(144, 12, 6),
                  const SizedBox(height: 9),
                  block(88, 10, 5),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DeviceLibraryPage extends StatefulWidget {
  const DeviceLibraryPage({
    super.key,
    required this.library,
    this.parent,
    this.entry,
    this.onSelectTrack,
    this.focusSearch = false,
    this.initialKind,
    this.startTab,
  });

  final LocalMusicLibrary library;
  final LocalCollectionParent? parent;
  final LocalCollectionEntry? entry;
  final Future<bool> Function(Track)? onSelectTrack;
  final bool focusSearch;
  final LocalCollectionKind? initialKind;

  /// Category chip selected when the root library first opens; the page stays a
  /// root page, unlike [initialKind]. Lets samples land on e.g. the playlist list.
  final LocalCollectionKind? startTab;

  @override
  State<DeviceLibraryPage> createState() => _DeviceLibraryPageState();
}

class _DeviceLibraryPageState extends State<DeviceLibraryPage>
    with TickerProviderStateMixin, PageActivity {
  static const _collections = LocalCollections();
  late final StreamSubscription<LocalScanSnapshot> _scanEvents;
  final _search = TextEditingController();
  final _position = RememberedScroll();
  final _trackList = GlobalKey();
  final _catalogList = GlobalKey();
  var _albumPages = LibraryPageWindow<Album?>();
  var _groupPages = LibraryPageWindow<LocalCollectionEntry>();
  static const _albumSize = 60, _groupSize = 50;
  bool get _pagedAlbums =>
      _albumGrid && _total > _albumSize * LibraryPageWindow.capacity;
  bool get _pagedGroups =>
      (_groupList || _playlistList) &&
      _total > _groupSize * LibraryPageWindow.capacity;
  bool get _pagedDetail =>
      (_playlistDetail || _artistDetail) &&
      _total > _groupSize * LibraryPageWindow.capacity;

  /// 换排序或筛选时，屏幕上的项从旧位置滑到新结果里的位置。
  late final _sortMotion = SortMotion(vsync: this);
  Widget _slot(Object id, Widget child) =>
      SortSlot(motion: _sortMotion, id: id, child: child);

  /// 歌单里移除一首：那一行先收起，收完再写入，刷新后复位。
  late final _leave = FixedRowLeave(vsync: this);
  ScrollController get _scroll => _position.controller;
  late final _memory = widget.onSelectTrack == null
      ? PageMemory.maybeOf(context)
      : null;
  late final _memoryKey = switch ((
    widget.parent,
    widget.entry,
    widget.initialKind ?? widget.startTab,
  )) {
    (final parent?, final entry?, _) =>
      'local/${parent.name}/${Uri.encodeComponent(entry.id)}',
    (_, _, final kind?) => 'local/view/${kind.name}',
    _ => 'local/main',
  };
  String _optionsKey(LocalCollectionKind kind) =>
      '$_memoryKey/${kind.name}/browse';

  void _rememberOptions(LocalCollectionKind kind, LibraryBrowse? options) {
    if (options == null) {
      _choices.remove(kind);
    } else {
      _choices[kind] = options;
    }
    _memory?.write(_optionsKey(kind), options?.snapshot());
    _position.reset();
  }

  final _frost = FrostController();

  /// 页内搜索开关。只有搜索键、返回拦截和浮钮订阅它，开关时不重建整页。
  final _searchOpen = ValueNotifier(false);
  bool get _searching => _searchOpen.value;
  late final _revealMotion = AnimationController(vsync: this);
  late final _reveal = searchRevealCurve(_revealMotion);
  Timer? _debounce;
  List<Track> _tracks = [];
  Map<String, Object?>? _loadedCollection;
  // A page can contain fewer than 50 playable entries. Keep the actual
  // boundaries, including repeated playlist members, for queue handoff.
  final _collectionEnds = <(int, int)>[];
  final _songs = DeviceSongWindow();
  // 大库从首屏起就有完整的滚动范围，缺行由可取消的窗口请求补齐。
  bool get _virtualSongs => _allSongs && _total > _maxTrackPage;
  int get _rowCount => _virtualSongs || _pagedDetail
      ? _total
      : (_allSongs ? _songs.end : _tracks.length);
  int? _currentMember(PlayerController player) {
    if (_editablePlaylist == null) return null;
    final state = player.nativeState;
    if (state.playlistId != null) {
      return state.playlistId == widget.entry!.id
          ? state.playlistMemberId
          : null;
    }
    // Older hosts do not echo member IDs. Use the exact submitted window,
    // only while the matching queue revision is still current.
    final index = state.queueIndex;
    if (index == null ||
        index < 0 ||
        index >= _submitted.length ||
        _submitted[index].$1 != state.trackId) {
      return null;
    }
    if (_submittedRevision == null && index == _submittedStart) {
      _submittedRevision = state.queueRevision;
    }
    return _submittedRevision == state.queueRevision
        ? _submitted[index].$2
        : null;
  }

  List<(String, int)> _submitted = const [];
  int? _submittedStart, _submittedRevision;

  int _indexOf(Track track, int? member, [int start = 0]) {
    if (_allSongs) return _songs.indexOf(track);
    if (_pagedDetail) {
      var first = -1;
      for (final page in _groupPages.pages) {
        final match = page.value.indexWhere(
          (row) =>
              row.track?.id == track.id &&
              (member == null || row.member?.id == member),
        );
        if (match < 0) continue;
        final index = page.key * _groupSize + match;
        if (first == -1 || index < first) first = index;
      }
      return first;
    }
    if (member == null) return _tracks.indexOf(track, start);
    final i = _playlistMembers.indexWhere((row) => row?.id == member, start);
    return i >= 0 && _tracks[i] == track ? i : -1;
  }

  String get _scrollKey =>
      '$_memoryKey/${_kind.name}/${Uri.encodeComponent(_query)}';
  Completer<void>? _gapRequest;
  int? _gapStart;
  bool _gapScheduled = false;
  Timer? _gapDelay;
  bool _replacePending = false;
  int? _pendingPage;
  bool _refreshPending = false;
  int? _failedGap;
  final _playlistMembers = <LocalPlaylistMember?>[];
  List<LocalCollectionEntry> _entries = [];
  List<Album> _albums = [];
  List<String>? _artistAlbums;
  late final _albumCatalog = DeviceAlbumCatalog(widget.library);
  LocalScanSnapshot? _scan;
  final _scanStatusValue = ValueNotifier(
    const LocalScanSnapshot(phase: LocalScanPhase.idle),
  );
  int? _next;
  ({String query, Map<String, Object?> browse})? _loadedSongQuery;
  int _total = 0;
  int? _playlistTotal;
  bool? _entryPinned;
  String _playlistScope = '';
  String? _playlistFolder;
  bool _queueBusy = false;
  bool get _playlistDetail => widget.parent == LocalCollectionParent.playlist;
  bool get _limitedPlaylist =>
      _playlistDetail && (_query.isNotEmpty || _browse.filtered);

  String _playlistCount(AppLocalizations l, LocalCollectionEntry entry) {
    if (_limitedPlaylist) {
      return '${l.playlistResults} ${l.trackCount(_total)} · ${l.playlistWhole} ${l.trackCount(_playlistTotal ?? entry.count)}';
    }
    return l.trackCount(_playlistTotal ?? entry.count);
  }

  int _generation = 0;
  bool _loading = false, _starting = false, _saving = false;
  bool _audioDenied = false, _scanStartFailed = false;
  bool? _needsAudioSettings;
  String? _error, _entryTitle, _entryCover;
  late var _kind =
      widget.initialKind ?? widget.startTab ?? LocalCollectionKind.songs;
  bool get _artistDetail => widget.parent == LocalCollectionParent.artist;
  bool selecting = false;
  final selected = <Object, String>{};
  final _selectedTracks = <String, Track>{};
  bool _selectionBusy = false;
  void _clearSelected() {
    _selectedTracks.clear();
    selected.clear();
  }

  final _choices = <LocalCollectionKind, LibraryBrowse>{};
  bool get _playlistList =>
      widget.parent == null && _kind == LocalCollectionKind.playlists;

  /// 歌单列表最前固定的「我喜欢」，内容就是本机收藏；读到之前为空。
  int? _likedCount;
  bool get _showLiked =>
      _playlistList &&
      _playlistScope.isEmpty &&
      _playlistFolder == null &&
      widget.onSelectTrack == null &&
      _query.isEmpty &&
      !_browse.filtered &&
      _likedCount != null;
  bool get _groupList =>
      widget.parent == null &&
      (_kind == LocalCollectionKind.artists ||
          _kind == LocalCollectionKind.folders);

  /// 流派列表由原生按名称排好，不提供排序和筛选。
  bool get _genreList =>
      widget.parent == null && _kind == LocalCollectionKind.genres;
  bool get _bandList =>
      widget.parent == null && _kind == LocalCollectionKind.bands;
  int _bandRevision = 0;
  BrowseSort get _defaultSort => _albumGrid
      ? BrowseSort.album
      : (_groupList || _playlistList)
      ? BrowseSort.name
      : BrowseSort.title;
  LibraryBrowse get _browse => _choices[_kind] ?? LibraryBrowse(_defaultSort);
  bool get _fileList =>
      widget.parent == LocalCollectionParent.playlist &&
      widget.entry!.id.startsWith('files:');
  bool _canManagePlaylist(LocalCollectionEntry entry) =>
      entry.editable ||
      entry.id.startsWith('files:') ||
      entry.id.startsWith('local:rule:');
  String? get _folderId =>
      widget.parent == LocalCollectionParent.folder &&
          widget.onSelectTrack == null
      ? widget.entry?.id
      : null;
  bool get _scopedSongs =>
      widget.parent != null ||
      const {
        LocalCollectionKind.liked,
        LocalCollectionKind.added,
        LocalCollectionKind.recent,
        LocalCollectionKind.frequent,
      }.contains(_kind);
  Map<String, Object?>? get _collectionBrowse {
    if (!_scopedSongs) return null;
    final explicit = _choices[_kind];
    if (explicit != null) return explicit.toNative();
    // Keep file-name matching in directories and the private file-list catalog.
    if (_query.isEmpty ||
        _fileList ||
        widget.parent == LocalCollectionParent.folder) {
      return null;
    }
    return const {'sort': 'Title'};
  }

  bool get _root =>
      widget.parent == null &&
      widget.onSelectTrack == null &&
      !widget.focusSearch &&
      widget.initialKind == null;
  bool get _allSongs =>
      _kind == LocalCollectionKind.songs && widget.parent == null;
  bool get _albumGrid =>
      _kind == LocalCollectionKind.albums && widget.parent == null;
  String get _query => _search.text.trim();
  bool get _scanning => _scan?.isScanning == true;
  // Native manual requests can take over the watcher. Both kinds show progress.
  bool get _manualScan => _scanning && _scan?.automatic != true;
  String? get _scanError {
    final scan = _scan;
    if (scan == null ||
        !scan.isFinished ||
        scan.phase == LocalScanPhase.cancelled) {
      return null;
    }
    return scan.errorCode ??
        (scan.partialPlaylists ? 'partialPlaylists' : null);
  }

  /// 首次加载等到读出标签设置之后，免得先查一个已被隐藏的分类。
  bool _started = false;

  /// 没记住上次的标签时，打开排在最前的标签。
  bool _openFirstTab = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    var hidden = false;
    if (_root) {
      _tabs = [
        for (final tab in LibraryTabLayout.maybeOf(
          context,
        ).visibleWhere((_) => true))
          tab.kind,
      ];
      // 当前分类在设置里被隐藏时，落到第一个仍显示的标签。
      hidden = widget.startTab == null && !_tabs.contains(_kind);
      if (hidden || (!_started && _openFirstTab)) _kind = _tabs.first;
    }
    if (!_started && pageActive) {
      _started = true;
      unawaited(_load());
    } else if (hidden && _started) {
      selecting = false;
      _clearSelected();
      _reload();
    }
  }

  @override
  void initState() {
    super.initState();
    if (_root && widget.startTab == null) {
      final remembered = _memory?.choice('local/main/kind', _tabs);
      _kind = remembered ?? _kind;
      _openFirstTab = remembered == null;
    }
    for (final kind in LocalCollectionKind.values) {
      final options = LibraryBrowse.recall(
        _memory?.read<String>(_optionsKey(kind)),
      );
      if (options != null) _choices[kind] = options;
    }
    localCollectionChanges.addListener(_refresh);
    _scroll.addListener(() => _frost.update(_scroll.offset));
    _scanEvents = widget.library.scanProgress.listen((scan) {
      if (!mounted) return;
      final wasScanning = _scanning;
      final wasManual = _manualScan;
      final previousError = _scanError;
      final finished =
          scan.isFinished &&
          (_scan?.id != scan.id || _scan?.isFinished != true);
      _scan = scan;
      if (!scan.automatic && (finished || _scanning)) {
        _scanStartFailed = _audioDenied = false;
      }
      // 手动和自动扫描共用置顶状态栏，仅在开始和结束时刷新页面。
      if (_scanning && pageActive) _scanStatusValue.value = scan;
      if (pageActive &&
          (wasScanning != _scanning ||
              (_root && wasManual != _manualScan) ||
              previousError != _scanError)) {
        setState(() {});
      }
      if (finished) {
        _refresh();
      }
    }, onError: (Object _) {});
    _scan = widget.library.activeScan;
    if (_scanning) _scanStatusValue.value = _scan!;
  }

  void _reload() {
    _debounce?.cancel();
    unawaited(_load());
  }

  @override
  void onPageActivityChanged(bool active) {
    if (!active) {
      _cancelGap();
      return;
    }
    if (_replacePending) {
      _replacePending = false;
      unawaited(_load(replace: true));
      return;
    }
    if (!_started) {
      // 首次依赖变更时先决定标签。若冷启动时应用已在后台，恢复后再加载。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && pageActive && !_started) {
          _started = true;
          unawaited(_load());
        }
      });
      return;
    }
    if (_scanning) _scanStatusValue.value = _scan!;
    if (_refreshPending) {
      _refresh();
    } else if (_pendingPage case final page?) {
      _pendingPage = null;
      unawaited(_load(more: page));
    } else if (_virtualSongs ||
        _pagedAlbums ||
        _pagedGroups ||
        _pagedDetail ||
        _songs.hasGaps ||
        _scan != null ||
        _position.restoring) {
      setState(() {});
    }
  }

  /// Re-reads what is already on screen (up to [_maxTrackPage] rows) without
  /// clearing it first, so edits elsewhere keep the scroll position.
  void _refresh() {
    if (_debounce?.isActive == true) return;
    if (!pageActive || _loading) {
      _refreshPending = true;
      return;
    }
    unawaited(_load(keep: !_position.restoring));
  }

  // EchoLibraryPlugin accepts at most 200 rows in a single tracks request.
  static const _maxTrackPage = DeviceSongWindow.maxRequest;

  int _songOffset(double pixels) => math.max(
    0,
    (pixels / TrackTile.extent).floor() - DeviceSongWindow.pageSize,
  );

  /// [replace] 用于换搜索词：不先清空，结果到了再整体替换并回到顶部。
  Future<void> _load({
    int? more,
    bool keep = false,
    bool replace = false,
    int batch = 1,
    bool sorted = false,
  }) async {
    if (!pageActive) {
      if (more != null) {
        if (more == _next && !_loading) _pendingPage = more;
      } else {
        if (replace || !keep) {
          _replacePending = true;
          if (sorted) _sortMotion.forget();
        } else {
          _refreshPending = true;
        }
      }
      return;
    }
    if (more != null &&
        (more != _next || _loading || _debounce?.isActive == true)) {
      return;
    }
    final generation = ++_generation;
    _cancelGap();
    _pendingPage = null;
    bool stillCurrent() {
      if (!mounted || generation != _generation) return false;
      if (pageActive) return true;
      if (sorted) _sortMotion.forget();
      if (replace) {
        _replacePending = true;
      } else if (more != null) {
        _pendingPage = more;
      } else {
        _refreshPending = true;
      }
      return false;
    }

    if (more == null) _refreshPending = false;
    final window = math.min(
      _maxTrackPage,
      math.max(_albumGrid ? _albums.length : _rowCount + _entries.length, 1),
    );
    setState(() {
      _loading = true;
      _error = null;
      _failedGap = null;
      if (more == null && !keep && !replace) {
        _albumPages = LibraryPageWindow();
        _groupPages = LibraryPageWindow();
        _songs.clear();
        _loadedSongQuery = null;
        _tracks = [];
        _collectionEnds.clear();
        _loadedCollection = null;
        _playlistMembers.clear();
        _entries = [];
        _albums = [];
        _next = null;
        _total = 0;
      }
    });
    try {
      if (_bandList) {
        // The band's own index handles filtering. A scan or local edit
        // invalidates credit counts, typing in the search field does not.
        if (!replace) _bandRevision++;
      } else if (_albumGrid) {
        final page = await _readAlbums(
          more ?? 0,
          keep && !_pagedAlbums ? math.max(window, _albumSize) : _albumSize,
        );
        if (!stillCurrent()) return;
        if (sorted && mounted) _sortMotion.play(context);
        setState(() {
          if (keep || replace) _albums = [];
          _albums.addAll(page.albums.map(displayDeviceAlbum).nonNulls);
          _total = page.totalCount;
          if (more == null) _albumPages = LibraryPageWindow();
          if (_pagedAlbums && more == null) {
            _albumPages.put(
              0,
              page.albums.take(_albumSize).map(displayDeviceAlbum).toList(),
            );
            _albums.clear();
          }
          _next =
              !_pagedAlbums &&
                  page.nextOffset != null &&
                  page.nextOffset! > (more ?? 0)
              ? page.nextOffset
              : null;
        });
      } else if (_allSongs) {
        final query = _query;
        final browse = _browse.toNative();
        // 固定行高可直接换算恢复位置。保留目标前的行供回滚和播放队列使用。
        final pixels = replace
            ? 0.0
            : keep && _scroll.hasClients
            ? _scroll.offset
            : _memory?.offset(_scrollKey) ?? 0.0;
        var offset = more ?? _songOffset(pixels);
        final limit = more == null && offset > 0
            ? _maxTrackPage
            : keep
            ? math.max(window, 50)
            : math.min(50 * batch, _maxTrackPage);
        Future<LocalTrackPage> read() => widget.library.tracks(
          query: query,
          offset: offset,
          limit: limit,
          browse: browse,
        );
        var page = await read();
        if (!stillCurrent()) return;
        // 上次退出后可能删掉了整段曲库。
        if (more == null &&
            offset > 0 &&
            page.tracks.isEmpty &&
            page.totalCount > 0) {
          offset = math.max(0, page.totalCount - limit);
          page = await read();
        }
        if (!stillCurrent()) return;
        if (sorted && mounted) _sortMotion.play(context);
        setState(() {
          if (more == null) _songs.clear();
          _songs.put(offset, page);
          _loadedSongQuery = (query: query, browse: browse);
          _total = page.totalCount;
          _next =
              !_virtualSongs &&
                  page.nextOffset != null &&
                  page.nextOffset! > offset
              ? page.nextOffset
              : null;
        });
      } else {
        if (_playlistList && more == null) unawaited(_loadLiked(generation));
        final source = <String, Object?>{
          'kind': _kind.name,
          'query': _query,
          'parentKind': widget.parent?.name,
          'parentId': widget.entry?.id,
          'collectionBrowse': ?_collectionBrowse,
        };
        final first = more ?? 1;
        final artistFirstPage = _artistDetail && first == 1 && _query.isEmpty;
        final page = keep && !_pagedDetail && !_pagedGroups
            ? (window + 49) ~/ 50
            : first + batch - 1;
        final countWhole = _limitedPlaylist && more == null;
        final pages = await Future.wait([
          for (var number = first; number <= page; number++)
            _collectionPage(number),
          if (countWhole)
            _collections.page(
              _kind,
              parent: widget.parent,
              parentId: widget.entry!.id,
            ),
        ]);
        final whole = countWhole ? pages.last.total : null;
        final results = countWhole ? pages.sublist(0, pages.length - 1) : pages;
        final result = (
          total: results.last.total,
          entries: [for (final r in results) ...r.entries],
        );
        if (!stillCurrent()) return;
        if (artistFirstPage && _artistAlbums == null) {
          final albums = result.entries
              .map((entry) => entry.track?.album?.trim() ?? '')
              .where((album) => album.isNotEmpty)
              .toSet()
              .take(3)
              .toList();
          _artistAlbums = albums;
        }
        if (sorted && mounted) _sortMotion.play(context);
        setState(() {
          if (keep || replace) {
            _entries = [];
            _tracks = [];
            _collectionEnds.clear();
            _playlistMembers.clear();
            final present = {
              for (final entry in result.entries) entry.member ?? entry.id,
            };
            final revision = result.entries.firstOrNull?.member?.revision;
            selected.removeWhere((id, _) {
              if (!replace &&
                  id is LocalPlaylistMember &&
                  id.revision == revision) {
                return false;
              }
              return !present.contains(id);
            });
          }
          _loadedCollection = source;
          var end = _tracks.length;
          for (final (i, page) in results.indexed) {
            end += page.entries.where((e) => e.track != null).length;
            _collectionEnds.add((end, first + i + 1));
          }
          for (final entry in result.entries) {
            if (entry.track case final track?) {
              _tracks.add(displayDeviceTrack(track));
              _playlistMembers.add(entry.member);
            } else {
              _entries.add(entry);
            }
          }
          _total = result.total;
          if (more == null) _groupPages = LibraryPageWindow();
          if (_pagedGroups || _pagedDetail) {
            for (final (i, part) in results.indexed) {
              _groupPages.put(first - 1 + i, part.entries);
            }
            _entries.clear();
          }
          if (_playlistDetail && more == null) _playlistTotal = whole ?? _total;
          _next =
              !_pagedGroups &&
                  !_pagedDetail &&
                  result.entries.isNotEmpty &&
                  page * 50 < _total
              ? page + 1
              : null;
        });
      }
      if (replace && _scroll.hasClients) _scroll.jumpTo(0);
    } on Exception {
      if (sorted) _sortMotion.forget();
      if (stillCurrent()) {
        setState(() => _error = context.l10n.libraryActionFailed);
      }
    } finally {
      if (mounted && generation == _generation) {
        if (pageActive) {
          setState(() => _loading = false);
        } else {
          _loading = false;
        }
        _leave.settle();
        if (_refreshPending && pageActive) _refresh();
      }
    }
  }

  Future<void> _loadLiked(int generation) async {
    try {
      final page = await _collections.page(LocalCollectionKind.liked);
      if (mounted && generation == _generation) {
        if (pageActive) {
          setState(() => _likedCount = page.total);
        } else {
          _refreshPending = true;
        }
      }
    } on Exception {
      // 读不到收藏时不显示这一行，其余歌单照常。
    }
  }

  void _openLiked() {
    _push(
      DeviceLibraryPage(
        library: widget.library,
        initialKind: LocalCollectionKind.liked,
      ),
    );
  }

  Future<LocalAlbumPage> _readAlbums(int offset, int limit) =>
      widget.library.albums(
        query: _query,
        offset: offset,
        limit: limit,
        sort: _browse.sort.name,
        descending: _browse.descending,
        browse: _browse.filtered ? _browse.nativeFilters : null,
      );

  Widget _missingCatalogRow(int index, {bool grid = false}) {
    final generation = _generation;
    final size = grid ? _albumSize : _groupSize;
    final key = index ~/ size;
    bool active() =>
        mounted &&
        pageActive &&
        generation == _generation &&
        !_loading &&
        _debounce?.isActive != true;
    void changed() => setState(() {});
    void validate(int total, int length, {int? revision}) {
      if (!active()) return;
      if (total != _total ||
          (revision != null &&
              revision != _playlistMembers.firstOrNull?.revision)) {
        _refresh();
      } else if (length != math.min(size, total - key * size)) {
        throw const FormatException('Incomplete library window');
      }
    }

    if (active()) {
      if (grid) {
        _albumPages.request(
          key,
          active: active,
          changed: changed,
          read: () async {
            final page = await _readAlbums(key * size, size);
            validate(page.totalCount, page.albums.length);
            return page.albums.map(displayDeviceAlbum).toList();
          },
        );
      } else {
        _groupPages.request(
          key,
          active: active,
          changed: changed,
          read: () async {
            final page = await _collectionPage(key + 1);
            validate(
              page.total,
              page.entries.length,
              revision: page.entries.firstOrNull?.member?.revision,
            );
            return page.entries;
          },
        );
      }
    }
    final window = grid ? _albumPages : _groupPages;
    if (window.failed(key)) {
      return Center(
        child: TextButton(
          onPressed: () => setState(() => window.retry(key)),
          child: Text(context.l10n.retry),
        ),
      );
    }
    if (grid) return ColoredBox(color: EchoColors.of(context).line);
    return const _SongPlaceholder();
  }

  LocalCollectionEntry? _detailRow(int index) =>
      _groupPages[index ~/ _groupSize]?.elementAtOrNull(index % _groupSize);

  Future<({int total, List<LocalCollectionEntry> entries})> _collectionPage(
    int page,
  ) => _collections.page(
    _kind,
    page: page,
    query: _query,
    parent: widget.parent,
    parentId: widget.entry?.id,
    browse: _collectionBrowse,
    playlistScope: _playlistList && _playlistScope.isNotEmpty
        ? _playlistScope
        : null,
    playlistFolder: _playlistList ? _playlistFolder : null,
    groupSort: (_groupList || _playlistList) ? _browse.sort.name : null,
    descending: (_groupList || _playlistList) && _browse.descending,
    groupFilter: _groupList && _browse.filtered ? _browse.nativeFilters : null,
  );

  /// 输入时旧结果留在原处，新结果到了再一次换上，列表不会先闪空。
  /// 进行中的旧查询立即作废；停顿 150 ms 再查，连续输入只查最后一次。
  void _onQueryChanged(String value) {
    _cancelGap();
    _generation++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), _queryNow);
  }

  void _queryNow() {
    _debounce?.cancel();
    _generation++;
    unawaited(_load(replace: true));
  }

  String _scopeLabel(AppLocalizations l) =>
      widget.entry?.title ??
      switch (_kind) {
        LocalCollectionKind.songs => l.localTracksHeader,
        LocalCollectionKind.albums => l.albums,
        LocalCollectionKind.artists => l.libraryArtists,
        LocalCollectionKind.bands => l.libraryBands,
        LocalCollectionKind.folders => l.folders,
        LocalCollectionKind.genres => l.libraryGenres,
        LocalCollectionKind.playlists => l.playlists,
        LocalCollectionKind.liked =>
          widget.initialKind == LocalCollectionKind.liked
              ? l.likedPlaylist
              : l.libraryFavorites,
        LocalCollectionKind.recent => l.libraryRecentPlayback,
        LocalCollectionKind.added => l.recentlyAdded,
        LocalCollectionKind.frequent => l.mostPlayedTracks,
      };

  void _clearFilters() {
    _debounce?.cancel();
    _rememberOptions(_kind, _browse.withoutFilters());
    _reload();
  }

  Future<void> _browseOptions() async {
    final next = await showLibraryBrowse(
      context,
      applied: _browse,
      sorts: _fileList
          ? [
              BrowseSort.title,
              BrowseSort.artist,
              BrowseSort.album,
              BrowseSort.duration,
            ]
          : _playlistList
          ? [BrowseSort.name, BrowseSort.count, BrowseSort.modified]
          : _albumGrid
          ? BrowseSort.deviceAlbums
          : _groupList
          ? BrowseSort.groups
          : BrowseSort.deviceTracks,
      formats: libraryFormats,
      showFilters: !_playlistList,
      showFavorites: !_fileList,
    );
    if (!mounted || next == null) return;
    _debounce?.cancel();
    _rememberOptions(_kind, next);
    // 等弹层收起再换，重排完整露出来；不先清空，旧结果留在原处，
    // 新结果到了再整体换上并滑到新位置。
    await SortMotion.afterSheet(context);
    if (!mounted) return;
    _sortMotion.remember(context);
    unawaited(_load(replace: true, sorted: true));
  }

  Future<void> _play(Track track, int index) async {
    if (_saving) return;
    final select = widget.onSelectTrack;
    if (select != null) {
      setState(() => _saving = true);
      try {
        if (await select(track) && mounted) Navigator.of(context).pop();
      } on Exception {
        if (mounted) showEchoToast(context, context.l10n.linkFailure);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      return;
    }
    final player = PlayerScope.read(context);
    if (_allSongs) {
      if (_songs[index] != track) {
        index = _songs.indexOf(track);
        if (index < 0) {
          player.play(track);
          return;
        }
      }
      final window = _songs.queueAt(index);
      final source = _loadedSongQuery;
      player.play(
        track,
        queue: window.tracks,
        startIndex: window.selected,
        continuation: source != null && window.cursor < _total
            ? {
                'query': source.query,
                'browse': source.browse,
                'cursor': window.cursor,
              }
            : null,
      );
      return;
    }
    final source = _loadedCollection;
    final List<Track> queue;
    final List<LocalPlaylistMember?> members;
    final int selectedIndex;
    final int? cursor;
    if (_pagedDetail) {
      final key = index ~/ _groupSize;
      final rows = _groupPages[key];
      selectedIndex = index % _groupSize;
      if (rows == null ||
          rows.elementAtOrNull(selectedIndex)?.track?.id != track.id) {
        return;
      }
      queue = [for (final row in rows) displayDeviceTrack(row.track!)];
      members = [for (final row in rows) row.member];
      cursor = (key + 1) * _groupSize < _total ? key + 2 : null;
    } else {
      if (index < 0 || index >= _tracks.length || _tracks[index] != track) {
        return;
      }
      final start = _tracks.length <= 200 ? 0 : math.max(0, index - 50);
      final boundary = _collectionEnds.lastWhere(
        (end) => end.$1 > index && end.$1 <= start + 200,
        orElse: () => (_tracks.length, 0),
      );
      final end = boundary.$1;
      cursor = end < _tracks.length ? boundary.$2 : _next;
      queue = _tracks.sublist(start, end);
      members = _playlistMembers.sublist(start, end);
      selectedIndex = index - start;
    }
    final member = members[selectedIndex];
    _submitted = member == null
        ? const []
        : [
            for (var i = 0; i < queue.length; i++)
              (queue[i].id, members[i]!.id),
          ];
    _submittedStart = selectedIndex;
    _submittedRevision = null;
    player.play(
      track,
      queue: queue,
      startIndex: selectedIndex,
      continuation:
          source != null &&
              (cursor != null || _folderId != null || member != null)
          ? {
              ...source,
              'cursor': ?cursor,
              'playlistRevision': ?member?.revision,
              if (member != null)
                'playlistMembers': [for (final row in _submitted) row.$2],
            }
          : null,
    );
  }

  Future<void> _scanDevice() async {
    if (_starting || _manualScan) return;
    setState(() {
      _starting = true;
      _audioDenied = _scanStartFailed = false;
    });
    try {
      if (await widget.library.scanLibrary() == null && mounted) {
        _needsAudioSettings = await const AppPermissions()
            .audioNeedsSettingsAfterDenial();
        _audioDenied = !_manualScan;
      }
    } on Exception {
      _scanStartFailed = true;
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _openAlbum(Album album, Object heroTag) {
    openAlbum(
      context,
      catalog: _albumCatalog,
      source: DeviceAlbumCatalog.source,
      album: album,
      heroTag: heroTag,
    );
  }

  void _open(LocalCollectionEntry entry) {
    final parent = switch (_kind) {
      LocalCollectionKind.albums => LocalCollectionParent.album,
      LocalCollectionKind.artists => LocalCollectionParent.artist,
      LocalCollectionKind.folders => LocalCollectionParent.folder,
      LocalCollectionKind.genres => LocalCollectionParent.genre,
      _ => LocalCollectionParent.playlist,
    };
    if (parent == LocalCollectionParent.artist) {
      openDeviceArtist(
        context,
        library: widget.library,
        entry: entry,
        settings: deviceCollectionSettings(parent, entry),
      );
      return;
    }
    Navigator.of(context).push(
      restoreDeviceLibraryRoute(
        widget.library,
        RouteSettings(
          name: 'memory/local-collection',
          arguments: {
            'parent': parent.name,
            'id': entry.id,
            'title':
                entry.title.isEmpty && parent == LocalCollectionParent.genre
                ? context.l10n.libraryUnknownGenre
                : entry.title,
            'subtitle': entry.subtitle,
            'count': entry.count,
            'coverId': entry.coverId,
            'editable': entry.editable,
            'folder': entry.folder,
            'pinned': entry.pinned,
          },
        ),
      )!,
    );
  }

  Future<void> _linkAction(Future<void> Function() action) async {
    if (_saving) return;
    _saving = true;
    try {
      await action();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.linkFailure);
    } finally {
      _saving = false;
    }
  }

  Future<void> _rename(LocalCollectionEntry entry) async {
    final id = await editDevicePlaylist(
      context,
      entry: entry,
      currentName: _entryTitle,
    );
    if (id != null && mounted) {
      setState(() => _entryTitle = id.$2);
    }
  }

  void _endSelection() => setState(() {
    selecting = false;
    _clearSelected();
  });

  /// 选曲器只返回一首。文件夹可批量加入歌单，移除只针对可编辑歌单的成员。
  bool get _canSelect =>
      widget.onSelectTrack == null &&
      (_allSongs ||
          _kind == LocalCollectionKind.liked ||
          _folderId != null ||
          _editablePlaylist != null);

  LocalCollectionEntry? get _editablePlaylist =>
      widget.parent == LocalCollectionParent.playlist &&
          widget.entry?.editable == true
      ? widget.entry
      : null;

  void _startSelection() => setState(() {
    selecting = true;
    _clearSelected();
  });

  void _selectFrom(Track track, Object key) {
    EchoHaptics.mediumImpact(context);
    setState(() {
      selecting = true;
      _clearSelected();
      selected[key] = track.id;
      _selectedTracks[track.id] = track;
    });
  }

  Future<void> _selectAllPlaylist(LocalCollectionEntry playlist) async {
    if (_selectionBusy || _loading || _debounce?.isActive == true) return;
    if (selected.length == _total) {
      setState(_clearSelected);
      return;
    }
    final generation = _generation;
    setState(() => _selectionBusy = true);
    try {
      final all = await _collections.selection(
        playlist.id,
        _query,
        _collectionBrowse,
      );
      if (!mounted || !selecting || generation != _generation) return;
      if (all.length != _total ||
          _playlistMembers.any((m) => m != null && !all.containsKey(m))) {
        showEchoToast(context, context.l10n.playlistContentChanged);
        _refresh();
        return;
      }
      setState(() {
        _clearSelected();
        selected.addAll(all);
      });
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, playlistFailure(context.l10n, error));
    } finally {
      if (mounted) setState(() => _selectionBusy = false);
    }
  }

  Future<void> _moveSelected(LocalCollectionEntry playlist) async {
    if (_selectionBusy ||
        selected.isEmpty ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final members = selected.keys.whereType<LocalPlaylistMember>().toList();
    final ids = selected.values.toList();
    if (members.length != ids.length) return;
    final l = context.l10n;
    try {
      final destination = await pickLocalPlaylist(
        context,
        trackIds: ids,
        exclude: playlist.id,
        allowRepeats: true,
        header: l.playlistMoveTo,
      );
      if (!mounted || destination == null) return;
      if ((destination.row?.count ?? 0) + ids.length > 10000) {
        showEchoToast(context, l.playlistTooLarge);
        return;
      }
      setState(() => _selectionBusy = true);
      final changed = await _collections.transfer(
        playlist.id,
        members,
        target: destination.id,
        name: destination.newName,
      );
      if (changed != members.length) throw const FormatException();
      localCollectionChanges.value++;
      if (!mounted) return;
      _endSelection();
      showEchoToast(context, l.playlistMoved);
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, playlistFailure(l, error));
    } finally {
      if (mounted && _selectionBusy) setState(() => _selectionBusy = false);
    }
  }

  Future<void> _editSelectedTags() async {
    if (_selectionBusy) return;
    final saved = <String>{};
    final ids = selected.values.toSet();
    // Select-all holds lightweight references. Read metadata only when the
    // user opens the tag editor, once per distinct track.
    if (!ids.every(_selectedTracks.containsKey)) {
      setState(() => _selectionBusy = true);
      final generation = _generation;
      try {
        for (final track in _tracks) {
          if (ids.contains(track.id)) _selectedTracks[track.id] = track;
        }
        final missing = ids.difference(_selectedTracks.keys.toSet());
        for (var n = 1; missing.isNotEmpty && (n - 1) * 50 < _total; n++) {
          final page = await _collectionPage(n);
          if (!mounted || !selecting || generation != _generation) return;
          for (final entry in page.entries) {
            if (entry.track case final track? when missing.remove(track.id)) {
              _selectedTracks[track.id] = displayDeviceTrack(track);
            }
          }
        }
        if (missing.isNotEmpty) throw const FormatException();
      } on Exception {
        if (mounted) {
          showEchoToast(context, context.l10n.playlistContentChanged);
        }
        return;
      } finally {
        if (mounted) setState(() => _selectionBusy = false);
      }
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => LibraryTagBatch(
          tracks: [for (final id in ids) _selectedTracks[id]!],
          library: widget.library,
          onApplied: saved.addAll,
        ),
      ),
    );
    if (!mounted || saved.isEmpty) return;
    setState(() {
      selected.removeWhere((_, id) => saved.contains(id));
      selecting = selected.isNotEmpty;
    });
  }

  Future<void> _addSelected() async {
    final trackIds = selected.values.toSet().toList();
    if (await chooseDevicePlaylist(context, trackIds) && mounted) {
      _endSelection();
    }
  }

  Future<void> _removeSelected(LocalCollectionEntry entry) async {
    final l10n = context.l10n;
    final members = selected.keys.whereType<LocalPlaylistMember>().toList();
    if (members.length > 1) {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          content: Text(l10n.playlistRemoveCount(members.length)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.remove),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (await removeDevicePlaylistTracks(context, entry.id, members) &&
        mounted) {
      _endSelection();
    }
  }

  Future<void> _addSongs(LocalCollectionEntry entry) async {
    await Navigator.push<List<String>>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaylistTrackPicker(
          library: widget.library,
          playlistId: entry.id,
          title: _entryTitle ?? entry.title,
          onAdd: (tracks) => addPickedTracksToDevicePlaylist(
            context,
            entry.id,
            [for (final track in tracks) track.id],
          ),
        ),
      ),
    );
  }

  /// 歌单操作。[fromList] 为 true 时是在歌单列表里长按某一行，不在该歌单页内。
  Future<void> _queuePlaylist(
    String id,
    PlaylistAction action, {
    required bool fromList,
  }) async {
    if (_queueBusy) return;
    setState(() => _queueBusy = true);
    final player = PlayerScope.read(context);
    final l = context.l10n;
    try {
      final append = action == PlaylistAction.enqueue;
      Future<void> dispatch() => const LocalPlaybackQueue().playlist(
        id,
        append ? 'append' : action.name,
        query: fromList ? '' : _query,
        browse: fromList ? null : _collectionBrowse,
      );
      if (append &&
          player.track != null &&
          !player.isRadio &&
          !player.isPodcast) {
        await dispatch();
      } else {
        await player.startLocal(dispatch);
      }
      if (!mounted) return;
      if (append) {
        showEchoToast(context, l.addedToQueue);
      } else {
        _submitted = const [];
      }
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, playlistFailure(l, error));
    } finally {
      if (mounted) setState(() => _queueBusy = false);
    }
  }

  Future<void> _playlistActions(
    LocalCollectionEntry entry, {
    bool fromList = false,
  }) async {
    if (fromList) EchoHaptics.selectionClick(context);
    final fileList = fromList ? entry.id.startsWith('files:') : _fileList;
    final smart = entry.id.startsWith('local:rule:');
    final title = fromList ? entry.title : _entryTitle ?? entry.title;
    const tools = LocalLibraryTools();
    Map<String, Object?>? rule;
    if (smart) {
      try {
        rule = await tools.smartRule(entry.id);
      } on Exception {
        if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
        return;
      }
      if (!mounted || rule == null) return;
    }
    final pinned = smart
        ? (rule?['pinned'] == true)
        : fromList
        ? entry.pinned
        : _entryPinned ?? entry.pinned;
    final l = context.l10n;
    final action = await showPlaylistActions(
      context,
      title: title,
      cover: CoverImage(
        CoverArt(
          entry.id.hashCode,
          localTrackId: fromList ? entry.coverId : _entryCover ?? entry.coverId,
        ),
        radius: 10,
      ),
      detail: fromList ? l.trackCount(entry.count) : _playlistCount(l, entry),
      canPlay: fromList && (entry.count > 0 || smart),
      canOrganize: true,
      canClean: AppUpdates.isAndroid && !fileList,
      canSubscribe: AppUpdates.isAndroid && !fileList && !smart && entry.editable,
      smart: smart,
      canPin: AppUpdates.isAndroid && !fileList && !smart,
      canManageMissing: AppUpdates.isAndroid && !fileList && entry.editable,
      canWriteNfc: !fileList && !smart && NfcMusicHost.of(context) != null,
      canAdd: !smart,
      canSelect: entry.editable,
      canOrder: !smart,
      canRename: !smart,
      canExport: true,
      canShare: true,
      canCopy: true,
      canChangeCover: !smart,
      pinnedToHome: pinned,
      inPage: !fromList,
    );
    if (action == null || !mounted) return;
    switch (action) {
      case PlaylistAction.care:
        await openLibraryCare(
          context,
          parent: LocalCollectionParent.playlist,
          id: entry.id,
          title: title,
        );
        if (mounted) _reload();
      case PlaylistAction.subscriptions:
        await openPlaylistSubscriptions(context, entry.id, title);
        if (mounted) _reload();
      case PlaylistAction.play ||
          PlaylistAction.shuffle ||
          PlaylistAction.enqueue:
        await _queuePlaylist(entry.id, action, fromList: fromList);
      case PlaylistAction.folder:
        final path = await choosePlaylistFolder(context, editing: true);
        if (!mounted || path == null) return;
        try {
          if (!await _collections.organize(entry.id, folder: path)) {
            throw const FormatException();
          }
          localCollectionChanges.value++;
          if (mounted) {
            showEchoToast(context, path.isEmpty ? l.playlistUngrouped : path);
          }
        } on Exception catch (error) {
          if (mounted) showEchoToast(context, playlistFailure(l, error));
        }
      case PlaylistAction.missing:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => LibraryRepairPage(
              library: widget.library,
              playlistId: entry.id,
              playlistTitle: title,
            ),
          ),
        );
      case PlaylistAction.add:
        if (fileList) {
          unawaited(createFileList(context, id: entry.id, currentName: title));
        } else {
          unawaited(_addSongs(entry));
        }
      case PlaylistAction.select:
        _startSelection();
      case PlaylistAction.order:
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => DevicePlaylistOrderPage(playlistId: entry.id),
          ),
        );
      case PlaylistAction.shortcut:
        unawaited(
          pinCollectionPlayback(
            context,
            LocalCollectionParent.playlist,
            entry.id,
            title,
          ),
        );
      case PlaylistAction.nfc:
        unawaited(NfcMusicHost.write(context, 'playlist', entry.id, title));
      case PlaylistAction.rules:
        final name = await Navigator.push<String>(
          context,
          MaterialPageRoute(
            builder: (_) => SmartPlaylistPage(
              initial: {...?rule, 'id': entry.id, 'name': title},
            ),
          ),
        );
        if (mounted && !fromList && name != null) {
          setState(() => _entryTitle = name);
        }
      case PlaylistAction.pinHome:
        try {
          final done = smart
              ? await tools.pinSmartPlaylist(entry.id, !pinned)
              : await _collections.organize(entry.id, pinned: !pinned);
          if (!done) throw const FormatException();
          localCollectionChanges.value++;
          if (mounted) {
            if (!fromList) setState(() => _entryPinned = !pinned);
            showEchoToast(
              context,
              pinned ? l.playlistUnpinHome : l.playlistPinHome,
            );
          }
        } on Exception catch (error) {
          if (mounted) showEchoToast(context, playlistFailure(l, error));
        }
      case PlaylistAction.copy || PlaylistAction.export || PlaylistAction.share:
        final query = fromList ? '' : _query;
        final browse = fromList ? null : _collectionBrowse;
        var view = false;
        if (query.isNotEmpty || browse != null) {
          final choice = await showActionSheet<bool>(
            context,
            title: switch (action) {
              PlaylistAction.share => l.playlistShare,
              PlaylistAction.export => l.playlistExportFile,
              _ => smart ? l.playlistSmartCopy : l.playlistCopy,
            },
            rows: [
              (
                false,
                Icons.queue_music_rounded,
                '${l.playlistWhole} · ${l.trackCount(_playlistTotal ?? entry.count)}',
              ),
              if (_total > 0)
                (
                  true,
                  Icons.filter_list_rounded,
                  '${l.playlistResults} · ${l.trackCount(_total)}',
                ),
            ],
          );
          if (!mounted || choice == null) return;
          view = choice;
        }
        if (action == PlaylistAction.copy) {
          await copyDevicePlaylist(
            context,
            entry.id,
            currentView: view,
            query: query,
            browse: browse,
          );
        } else {
          await exportM3uPlaylist(
            context,
            entry,
            title,
            inPage: view,
            query: view ? query : '',
            browse: view ? browse : null,
            share: action == PlaylistAction.share,
          );
        }
      case PlaylistAction.cover:
        final cover = await changeDevicePlaylistCover(context, entry.id);
        if (mounted && !fromList && cover != null) {
          setState(() => _entryCover = cover);
        }
      case PlaylistAction.rename:
        unawaited(
          fromList ? editDevicePlaylist(context, entry: entry) : _rename(entry),
        );
      case PlaylistAction.delete:
        unawaited(
          deleteDevicePlaylist(context, entry, leave: !fromList, name: title),
        );
    }
  }

  Widget _selectionHeader(double top) {
    final playlist = _editablePlaylist;
    return PinnedHeaderSliver(
      child: FrostedBar(
        frost: _frost,
        child: Padding(
          padding: EdgeInsets.only(top: top),
          child: DeviceTrackSelectionBar(
            count: selected.length,
            busy: _selectionBusy,
            allSelected: _total > 0 && selected.length == _total,
            onSelectAll: playlist == null
                ? null
                : () => _selectAllPlaylist(playlist),
            onMove: playlist == null ? null : () => _moveSelected(playlist),
            onAdd: _addSelected,
            onRemove: playlist == null ? null : () => _removeSelected(playlist),
            onEdit: _editSelectedTags,
            onCancel: _endSelection,
          ),
        ),
      ),
    );
  }

  Widget _selectButton(AppLocalizations l10n) => TrackSelectionButton(
    label: l10n.libraryMultiSelect,
    onTap: _startSelection,
  );

  /// 首页标签：顺序和显示与否来自设置「曲库 · 曲库标签」，见 [LibraryTabLayout]。
  List<LocalCollectionKind> _tabs = [
    for (final tab in LibraryTab.values) tab.kind,
  ];
  static const _bar = 52.0,
      _searchRow = SearchRevealRow.extent,
      _scanRow = 26.0;

  void _selectKind(LocalCollectionKind kind) {
    if (_kind == kind) return;
    selecting = false;
    _clearSelected();
    _kind = kind;
    if (_root && widget.startTab == null) {
      _memory?.write('local/main/kind', kind.name);
    }
    _reload();
  }

  void _toggleSearch() {
    final open = !_searching;
    _searchOpen.value = open;
    playSearchReveal(context, _revealMotion, open: open);
    if (open) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_search.text.isNotEmpty) {
      _search.clear();
      _queryNow();
    }
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _searchAll() {
    final term = _query;
    final initial = _searching || term.isNotEmpty ? term : null;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'memory/library-search'),
        builder: (_) =>
            UnifiedSearchPage(library: widget.library, initialQuery: initial),
      ),
    );
  }

  /// 页头「更多」：低频的整库操作收在这里，页头只留标签和三个图标。
  Future<void> _moreActions() async {
    final l10n = context.l10n;
    final playlists = _kind == LocalCollectionKind.playlists;
    final cancellableId = _scanning ? _scan?.id : null;
    final action = await showActionSheet<String>(
      context,
      title: l10n.localLibrary,
      rows: [
        if (playlists) ...[
          ('new', Icons.add_rounded, l10n.newPlaylist),
          ('smart', Icons.auto_awesome_outlined, l10n.librarySmartList),
          ('files', Icons.description_outlined, l10n.libraryFileList),
          ('m3u', Icons.file_download_outlined, l10n.playlistM3uImport),
          ('history', Icons.history_rounded, l10n.playlistHistory),
        ],
        if (_canSelect && !selecting)
          ('select', Icons.checklist_rounded, l10n.playlistSelectSongs),
        ('unified', Icons.travel_explore_rounded, l10n.libraryUnifiedSearch),
        if (cancellableId != null)
          ('cancelScan', Icons.stop_rounded, l10n.cancel),
        if (!_manualScan || cancellableId == null)
          ('scan', Icons.radar_rounded, l10n.scanLocalMusic),
        ('folders', Icons.folder_outlined, l10n.libraryFolderManage),
        ('hidden', Icons.visibility_off_outlined, l10n.hiddenTracks),
        if (AppUpdates.isAndroid)
          ('care', Icons.cleaning_services_outlined, l10n.libraryCare),
        ('repair', Icons.healing_outlined, l10n.libraryRepair),
      ],
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'new':
        unawaited(editDevicePlaylist(context));
      case 'smart':
        _push(const SmartPlaylistPage());
      case 'files':
        unawaited(createFileList(context));
      case 'history':
        _push(const PlaylistHistoryPage());
      case 'm3u':
        unawaited(importM3uPlaylist(context));
      case 'select':
        _startSelection();
      case 'unified':
        _searchAll();
      case 'scan':
        if (!_starting) unawaited(_scanDevice());
      case 'cancelScan':
        if (cancellableId == null || !_scanning || _scan?.id != cancellableId) {
          return;
        }
        try {
          await widget.library.cancelScan(cancellableId);
        } on Exception {
          if (mounted) showEchoToast(context, l10n.libraryActionFailed);
        }
      case 'folders':
        _push(DeviceFoldersPage(library: widget.library));
      case 'hidden':
        _push(const HiddenTracksPage());
      case 'care':
        await openLibraryCare(context);
        if (mounted) _reload();
      case 'repair':
        _push(LibraryRepairPage(library: widget.library));
    }
  }

  /// 曲库首页的页头：吸顶毛玻璃，一行标签 + 排序 / 搜索 / 更多，
  /// 搜索框按需展开。与 [LibraryPage] 的页头同一套做法。
  Widget _rootHeader(
    AppLocalizations l10n,
    Map<LocalCollectionKind, String> labels,
    bool bottomSearch,
  ) {
    final top = MediaQuery.paddingOf(context).top;
    return SliverPersistentHeader(
      pinned: true,
      delegate: FrostedHeaderDelegate(
        extent: top + _bar + (_scanning ? _scanRow : 0),
        grow: _reveal,
        growExtent: _searchRow,
        frost: _frost,
        child: Padding(
          padding: EdgeInsets.only(top: top),
          child: Column(
            children: [
              SizedBox(
                height: _bar,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: MorphTabs(
                          labels: [for (final k in _tabs) labels[k]!],
                          index: math.max(0, _tabs.indexOf(_kind)),
                          onChanged: (i) => _selectKind(_tabs[i]),
                          gap: 16,
                        ),
                      ),
                    ),
                    if (!_genreList && !_bandList)
                      LibraryBrowseButton(
                        options: _browse,
                        sorted: _browse.sort != _defaultSort,
                        onTap: _browseOptions,
                      ),
                    if (!bottomSearch)
                      SearchToggleButton(
                        open: _searchOpen,
                        onTap: _toggleSearch,
                        searchLabel: l10n.searchLibrary,
                        closeLabel: l10n.cancel,
                      ),
                    EchoIconButton(
                      icon: Icons.more_horiz_rounded,
                      label: l10n.moreActions,
                      onTap: _moreActions,
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              if (_scanning)
                SizedBox(
                  height: _scanRow,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ValueListenableBuilder<LocalScanSnapshot>(
                        valueListenable: _scanStatusValue,
                        builder: (context, scan, _) => Text(
                          scanProgressLabel(l10n, scan),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: EchoColors.of(context).fg2,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              SearchRevealRow(
                animation: _reveal,
                child: Row(
                  children: [
                    Expanded(
                      child: EchoSearchField(
                        controller: _search,
                        hint: _bandList
                            ? l10n.bandSearch
                            : l10n.searchWithin(
                                labels[_kind] ?? l10n.localLibrary,
                              ),
                        onChanged: _onQueryChanged,
                        autofocus: true,
                        maxLength: 256,
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: _searchAll,
                      child: Text(l10n.searchEverywhere),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scanStatus(String fallback, Widget Function(String) build) {
    if (!_scanning || _error != null) return build(fallback);
    return ValueListenableBuilder<LocalScanSnapshot>(
      valueListenable: _scanStatusValue,
      builder: (context, scan, _) =>
          build(scanProgressLabel(context.l10n, scan)),
    );
  }

  Widget _filterSummary(String status) => FilteredResultSummary(
    status: status,
    options: _browse,
    clear: _clearFilters,
  );

  Widget _statusText(String status) => _scanStatus(status, _filterSummary);

  /// 首页显示数量或出错重试。扫描进度由固定页头显示。
  Widget _rootStatus(AppLocalizations l10n, String status) {
    final c = EchoColors.of(context);
    Widget link(String label, VoidCallback onTap) => Pressable(
      scale: .96,
      onTap: onTap,
      semanticLabel: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: c.fg,
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!selecting &&
              !_blank(true) &&
              (_total > 0 || (!_audioDenied && !_scanStartFailed)))
            Row(
              children: [
                Expanded(child: _filterSummary(status)),
                if (c.springChime)
                  SpringArt(
                    switch (_kind) {
                      LocalCollectionKind.songs => 'sing-along',
                      LocalCollectionKind.albums => 'snapshots',
                      LocalCollectionKind.artists ||
                      LocalCollectionKind.bands => 'encore',
                      LocalCollectionKind.folders => 'gift-box',
                      LocalCollectionKind.playlists => 'red-envelope',
                      LocalCollectionKind.liked => 'lucky-heart',
                      _ => 'parade',
                    },
                    width: 90,
                    height: 40,
                    fit: switch (_kind) {
                      LocalCollectionKind.folders ||
                      LocalCollectionKind.playlists ||
                      LocalCollectionKind.liked => BoxFit.contain,
                      _ => BoxFit.cover,
                    },
                    alignment: Alignment.centerRight,
                    decodeWidth: 768,
                  ),
                if (_canSelect && _rowCount > 0) _selectButton(l10n),
              ],
            ),
          if (_error != null) link(l10n.retry, _reload),
          if (_audioDenied)
            ScanAccessPrompt(
              library: widget.library,
              needsSettings: _needsAudioSettings,
              retry: _scanDevice,
            )
          else if (_scanStartFailed) ...[
            Text(
              l10n.scanStartFailed,
              style: TextStyle(fontSize: 14, color: c.fg2),
            ),
            Wrap(
              spacing: 18,
              children: [
                link(l10n.retry, _scanDevice),
                link(
                  l10n.chooseFolder,
                  () => _push(DeviceFoldersPage(library: widget.library)),
                ),
              ],
            ),
          ] else if (_scanError != null && _allSongs && !_starting)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                scanFailureLabel(l10n, _scanError),
                style: TextStyle(fontSize: 12.5, color: c.fg3),
              ),
            ),
        ],
      ),
    );
  }

  /// 加载完、没出错，列表仍为空。此时由占位说明原因，页头不再重复数量小字。
  bool _blank(bool pcFolders) =>
      !_loading &&
      !_audioDenied &&
      !_scanStartFailed &&
      !_scanning &&
      !_starting &&
      _error == null &&
      !selecting &&
      _total == 0 &&
      _rowCount == 0 &&
      _entries.isEmpty &&
      _albums.isEmpty &&
      !_showLiked &&
      // 文件夹页上方已列出电脑共享目录，本机为空时不再占位。
      !(_root &&
          _kind == LocalCollectionKind.folders &&
          ConnectedDevice.of(context).controller != null &&
          pcFolders);

  /// 加载完仍没有内容时的占位，按所在位置给出原因和下一步；有内容或还在加载时为 null。
  EchoEmptyState? _emptyState(AppLocalizations l10n, bool pcFolders) {
    if (!_blank(pcFolders)) return null;
    final query = _query.trim();
    void clearSearch() {
      _search.clear();
      _queryNow();
    }

    if (_playlistList &&
        (_playlistScope.isNotEmpty || _playlistFolder != null) &&
        query.isEmpty) {
      return EchoEmptyState(
        icon: Icons.folder_open_rounded,
        title: l10n.playlistNoMatch,
        action: l10n.clearFilters,
        onAction: () {
          _playlistScope = '';
          _playlistFolder = null;
          _queryNow();
        },
      );
    }
    if (_browse.filtered) {
      return EchoEmptyState(
        icon: Icons.filter_list_rounded,
        title: l10n.noMatchingTracks,
        secondary: query.isEmpty ? null : l10n.clearSearch,
        onSecondary: clearSearch,
        action: l10n.clearFilters,
        onAction: _clearFilters,
      );
    }
    if (query.isNotEmpty) {
      return EchoEmptyState(
        icon: Icons.search_rounded,
        title: l10n.searchNoResultsTitle(query),
        detail: l10n.searchNoResultsDetail,
        secondary: l10n.clearSearch,
        onSecondary: clearSearch,
      );
    }
    final entry = widget.entry;
    if (entry?.editable == true) {
      return EchoEmptyState(
        icon: Icons.queue_music_rounded,
        title: l10n.emptyPlaylist,
        detail: l10n.playlistEmptyDetail,
        action: l10n.playlistAddSongs,
        onAction: () => _addSongs(entry!),
      );
    }
    final scan = l10n.scanLocalMusic;
    void startScan() {
      if (!_starting) unawaited(_scanDevice());
    }

    return switch (_kind) {
      LocalCollectionKind.liked => EchoEmptyState(
        icon: Icons.favorite_border_rounded,
        title: l10n.emptyFavoritesTitle,
        detail: l10n.emptyFavoritesDetail,
      ),
      LocalCollectionKind.recent ||
      LocalCollectionKind.frequent => EchoEmptyState(
        icon: Icons.history_rounded,
        title: l10n.emptyRecentTitle,
        detail: l10n.historyEmptyDetail,
      ),
      LocalCollectionKind.playlists when _root => EchoEmptyState(
        icon: Icons.queue_music_rounded,
        title: l10n.playlistNoTargets,
        action: l10n.newPlaylist,
        onAction: () => unawaited(editDevicePlaylist(context)),
      ),
      _ when _root || _kind == LocalCollectionKind.added => EchoEmptyState(
        icon: Icons.library_music_outlined,
        title: l10n.emptyLibraryTitle,
        detail: l10n.emptyLibraryDetail,
        action: scan,
        onAction: startScan,
        secondary: l10n.chooseFolder,
        onSecondary: () => _push(DeviceFoldersPage(library: widget.library)),
      ),
      _ => EchoEmptyState(
        icon: Icons.inbox_outlined,
        title: l10n.emptyHereTitle,
      ),
    };
  }

  @override
  void dispose() {
    _cancelGap();
    localCollectionChanges.removeListener(_refresh);
    _debounce?.cancel();
    _search.dispose();
    _searchOpen.dispose();
    _revealMotion.dispose();
    _leave.dispose();
    _sortMotion.dispose();
    _position.dispose();
    _frost.dispose();
    unawaited(_scanEvents.cancel());
    _scanStatusValue.dispose();
    super.dispose();
  }

  /// 返回手势先退出多选、再收起搜索，都不在时才离开页面（标签根页即退出应用）。
  @override
  Widget build(BuildContext context) {
    final next = _next;
    _position.restore(
      context,
      _scrollKey,
      ready: pageActive && !_loading && _error == null,
      persist: _memory != null && _query.isEmpty,
      loadMore: next == null ? null : () => _load(more: next),
    );
    // 根页由 TabNavigator 铺底。推入的详情页没有 Scaffold，滑动时也要遮住下层列表。
    final page = _buildPage(context);
    return _root ? page : PageSurface(child: page);
  }

  Widget _buildPage(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _searchOpen,
    builder: (context, searching, page) => PopScope(
      canPop: !selecting && !searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          _endSelection();
        } else if (_searching) {
          _toggleSearch();
        }
      },
      child: page!,
    ),
    child: _page(context),
  );

  /// 文件夹详情：不是选曲、也不是从搜索进来时，换成封面叠放 + 播放胶囊的页头。
  bool get _folderView => _folderId != null && !widget.focusSearch;

  String _folderTitle(AppLocalizations l10n) =>
      _entryTitle ??
      (widget.entry!.title.isEmpty
          ? l10n.libraryRootFolder
          : widget.entry!.title);

  /// 文件夹页的吸顶栏：返回、滚过页头后淡入的文件夹名、排序与搜索，搜索框按需展开。
  Widget _folderHeader(AppLocalizations l10n) {
    final c = EchoColors.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return SliverPersistentHeader(
      pinned: true,
      delegate: FrostedHeaderDelegate(
        extent: top + _bar,
        grow: _reveal,
        growExtent: _searchRow,
        frost: _frost,
        child: Padding(
          padding: EdgeInsets.only(top: top),
          child: Column(
            children: [
              SizedBox(
                height: _bar,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    EchoIconButton(
                      icon: Icons.chevron_left_rounded,
                      iconSize: 32,
                      label: l10n.back,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: _scroll,
                        builder: (context, child) => Opacity(
                          opacity:
                              (((_scroll.hasClients ? _scroll.offset : 0) -
                                          64) /
                                      32)
                                  .clamp(0.0, 1.0),
                          child: child,
                        ),
                        child: Text(
                          _folderTitle(l10n),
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
                    if (!selecting && _rowCount > 0) _selectButton(l10n),
                    if (_choices.containsKey(_kind))
                      EchoIconButton(
                        label: l10n.libraryOriginalOrder,
                        icon: Icons.restore_rounded,
                        onTap: () {
                          _rememberOptions(_kind, null);
                          _reload();
                        },
                      ),
                    LibraryBrowseButton(
                      options: _browse,
                      sorted:
                          _choices.containsKey(_kind) ||
                          _browse.sort != _defaultSort,
                      onTap: _browseOptions,
                    ),
                    SearchToggleButton(
                      open: _searchOpen,
                      onTap: _toggleSearch,
                      searchLabel: l10n.searchLibrary,
                      closeLabel: l10n.cancel,
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              SearchRevealRow(
                animation: _reveal,
                child: EchoSearchField(
                  controller: _search,
                  hint: l10n.searchWithin(_scopeLabel(l10n)),
                  onChanged: _onQueryChanged,
                  autofocus: true,
                  maxLength: 256,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 页头下半：叠放封面、路径与统计，下面一行播放 / 随机。
  Widget _folderSummary(AppLocalizations l10n, String status) {
    final c = EchoColors.of(context);
    final player = PlayerScope.read(context);
    final entry = widget.entry!;
    final coverId = _entryCover ?? entry.coverId;
    final covers = <CoverArt>[];
    final albums = <String>{};
    if (coverId?.startsWith('playlist-cover:') != true) {
      for (final track in _tracks) {
        if (covers.length == 3) break;
        if (albums.add(track.album.isEmpty ? track.id : track.album)) {
          covers.add(track.cover);
        }
      }
    }
    if (covers.isEmpty) {
      covers.add(CoverArt(entry.id.hashCode, localTrackId: coverId));
    }
    final complete = _next == null && !_loading && _error == null;
    final formats = {for (final track in _tracks) track.quality.badge};
    final quality = complete && formats.length == 1
        ? _tracks.first.quality
        : null;
    final plain = _error == null && !_scanning && (_total > 0 || _loading);
    final meta = !plain
        ? status
        : [
            l10n.trackCount(_total > 0 ? _total : entry.count),
            if (complete && _tracks.isNotEmpty)
              formatSpan(
                _tracks.fold(Duration.zero, (sum, t) => sum + t.duration),
                l10n,
              ),
          ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _scanStatus(
          meta,
          (text) => FolderHeading(
            title: _folderTitle(l10n),
            path: entry.subtitle.isEmpty ? entry.id : entry.subtitle,
            covers: covers,
            meta: text,
            quality: quality,
          ),
        ),
        if (_browse.filtered && !_blank(false))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LibraryFilterTag(options: _browse, clear: _clearFilters),
          ),
        // 读取失败时重试入口展开淡入，恢复后收起。
        Presence(
          visible: _error != null,
          child: Pressable(
            scale: .96,
            onTap: _reload,
            semanticLabel: l10n.retry,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Text(
                l10n.retry,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: c.fg,
                ),
              ),
            ),
          ),
        ),
        if (_tracks.isNotEmpty)
          PlayerSelector<(Track?, bool)>(
            player: player,
            select: (p) => (p.track, p.playing),
            builder: (_, state) {
              final inFolder = _tracks.contains(state.$1);
              final (playIcon, playLabel) = !inFolder
                  ? (Icons.play_arrow_rounded, l10n.play)
                  : state.$2
                  ? (Icons.pause_rounded, l10n.pause)
                  : (Icons.play_arrow_rounded, l10n.resume);
              return FolderActions(
                playIcon: playIcon,
                playLabel: playLabel,
                onPlay: () =>
                    inFolder ? player.toggle() : _play(_tracks.first, 0),
                onShuffle: _shuffleFolder,
              );
            },
          )
        else
          const SizedBox(height: 18),
      ],
    );
  }

  /// 随机播放分批打乱，避免一次读取整个目录，也不修改顺序播放的续听位置。
  void _shuffleFolder() {
    if (_tracks.isEmpty) return;
    final source = _loadedCollection;
    final end = _collectionEnds.lastWhere(
      (page) => page.$1 <= 200,
      orElse: () => (_tracks.length, 0),
    );
    final pool = _tracks.sublist(0, end.$1)..shuffle();
    final cursor = end.$1 < _tracks.length ? end.$2 : _next;
    PlayerScope.read(context).play(
      pool.first,
      queue: pool,
      startIndex: 0,
      continuation: source != null && cursor != null
          ? {...source, 'cursor': cursor, 'shufflePages': true}
          : null,
    );
  }

  /// 回滚和跳转都只读取附近一段。切歌、换查询或发起新一轮刷新后丢弃旧结果。
  void _mergeSongWindow(int offset, LocalTrackPage page) {
    // 窗口边界发现了增删，旧排名已不可靠。
    if (page.totalCount != _total) _songs.clear();
    _songs.put(offset, page);
    _total = page.totalCount;
    _next = !_virtualSongs && _songs.end < _total ? _songs.end : null;
  }

  void _cancelGap() {
    _gapDelay?.cancel();
    _gapDelay = null;
    _gapRequest?.complete();
    _gapRequest = null;
    _gapStart = null;
  }

  Future<void> _readSongWindow(int index, {Track? expected}) async {
    final source = _loadedSongQuery;
    if (source == null || _loading || _debounce?.isActive == true) return;
    final generation = _generation;
    var offset = _songs.windowStart(index);
    final player = PlayerScope.read(context);
    _cancelGap();
    final request = expected == null ? Completer<void>() : null;
    if (request != null) {
      _gapRequest = request;
      _gapStart = offset;
    }
    bool valid() =>
        generation == _generation &&
        pageActive &&
        (request == null
            ? player.track == expected
            : identical(request, _gapRequest));
    try {
      Future<LocalTrackPage> read({int? knownCount}) => request == null
          ? widget.library.tracks(
              query: source.query,
              browse: source.browse,
              offset: offset,
              limit: _maxTrackPage,
            )
          : widget.library.visibleTrackWindow(
              query: source.query,
              browse: source.browse,
              knownCount: knownCount,
              offset: offset,
              limit: _maxTrackPage,
              abort: request.future,
            );
      var page = await read(knownCount: _total);
      if (!mounted || !valid()) return;
      // 拖动期间扫描可能移除了整段曲目。一次补齐新末页，避免先跳回第一屏。
      if (expected == null &&
          page.tracks.isEmpty &&
          page.totalCount > 0 &&
          offset >= page.totalCount) {
        offset = math.max(0, page.totalCount - _maxTrackPage);
        page = await read();
        if (!mounted || !valid()) return;
      }
      if (expected != null &&
          page.tracks.elementAtOrNull(index - offset)?.id != expected.id) {
        // 排名查询和取页之间曲库可能改变，不能跳到同一位置的另一首歌。
        return;
      }
      setState(() {
        _mergeSongWindow(offset, page);
        _failedGap = index < _total && _songs[index] == null ? index : null;
      });
    } on Exception {
      if (!mounted || !valid()) return;
      if (expected == null) {
        setState(() => _failedGap = index);
      } else {
        showEchoToast(context, context.l10n.libraryActionFailed);
      }
    } finally {
      if (request != null && identical(request, _gapRequest)) {
        _gapRequest = null;
        _gapStart = null;
      }
    }
  }

  Widget _missingSong(int index) {
    if (_failedGap case final failed?
        when (failed - index).abs() < DeviceSongWindow.pageSize) {
      return const _SongPlaceholder();
    }
    final start = _gapStart;
    final covered =
        start != null && index >= start && index < start + _maxTrackPage;
    if (pageActive &&
        !_loading &&
        !_position.restoring &&
        !_gapScheduled &&
        !covered) {
      _gapScheduled = true;
      final generation = _generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _gapScheduled = false;
        if (!mounted ||
            !pageActive ||
            generation != _generation ||
            _songs[index] != null) {
          return;
        }
        // 第一次缺页立即查。连续掠过另一窗口时，只为最终停留的位置补页。
        if (_gapRequest == null && _gapDelay == null) {
          unawaited(_readSongWindow(index));
          return;
        }
        _cancelGap();
        _gapStart = _songs.windowStart(index);
        _gapDelay = Timer(const Duration(milliseconds: 32), () {
          _gapDelay = null;
          _gapStart = null;
          if (mounted &&
              pageActive &&
              generation == _generation &&
              _songs[index] == null) {
            unawaited(_readSongWindow(index));
          }
        });
      });
    }
    // 保留行高和图文轮廓，切换窗口时不出现整屏空白。
    return const _SongPlaceholder();
  }

  /// 安卓按相同的查询、排序和筛选定位。旧宿主和集合页仍可逐页查找。
  Future<int?> _revealCurrent() async {
    final player = PlayerScope.read(context);
    final track = player.track;
    if (track == null || _loading || _debounce?.isActive == true) return null;
    final source = _loadedSongQuery;
    if (_allSongs && source != null) {
      final generation = _generation;
      try {
        final rank = await widget.library.trackIndex(
          track.id,
          query: source.query,
          browse: source.browse,
        );
        if (!mounted ||
            !pageActive ||
            _generation != generation ||
            player.track != track) {
          return null;
        }
        if (rank != null) {
          if (rank < 0) return null;
          await _readSongWindow(rank, expected: track);
          if (!mounted ||
              !pageActive ||
              _generation != generation ||
              player.track != track) {
            return null;
          }
          return _songs[rank] == track ? rank : null;
        }
        // 旧宿主没有排名接口。恢复后前面可能有空窗，只缓存命中的页，
        // 避免寻找远处曲目时淘汰用户仍在看的页面。
        var offset = _songs.hasGaps ? 0 : _songs.end;
        while (offset < _total && offset < 10000) {
          final page = await widget.library.tracks(
            query: source.query,
            browse: source.browse,
            offset: offset,
            limit: _maxTrackPage,
          );
          if (!mounted ||
              !pageActive ||
              _generation != generation ||
              player.track != track) {
            return null;
          }
          final found = page.tracks.indexWhere((row) => row.id == track.id);
          if (found >= 0) {
            setState(() => _mergeSongWindow(offset, page));
            return offset + found;
          }
          final next = page.nextOffset;
          if (next == null || next <= offset) return null;
          offset = next;
        }
        return null;
      } on Exception {
        if (mounted && generation == _generation && player.track == track) {
          showEchoToast(context, context.l10n.libraryActionFailed);
        }
        return null;
      }
    }
    var start = 0;
    final member = _currentMember(player);
    if (_pagedDetail) {
      final generation = _generation;
      try {
        for (var n = 0; n * _groupSize < math.min(_total, 10000); n++) {
          final rows = _groupPages[n] ?? (await _collectionPage(n + 1)).entries;
          if (!mounted ||
              !pageActive ||
              generation != _generation ||
              player.track != track ||
              member != _currentMember(player)) {
            return null;
          }
          final match = rows.indexWhere(
            (row) =>
                row.track?.id == track.id &&
                (member == null || member == row.member?.id),
          );
          if (match < 0) continue;
          setState(() => _groupPages.put(n, rows));
          return n * _groupSize + match;
        }
      } on Exception {
        if (mounted && generation == _generation) {
          showEchoToast(context, context.l10n.libraryActionFailed);
        }
      }
      return null;
    }
    while (mounted &&
        pageActive &&
        player.track == track &&
        _currentMember(player) == member) {
      final i = _indexOf(track, member, start);
      if (i >= 0) return i;
      final next = _next;
      if (next == null || _error != null || _loading || _rowCount >= 10000) {
        return null;
      }
      start = _rowCount;
      final expected = _generation + 1;
      await _load(more: next, batch: 10);
      if (_generation != expected || (_next != null && _next! <= next)) {
        return null;
      }
    }
    return null;
  }

  Widget _trackSliver({
    required Widget Function(BuildContext, int, Track, bool?) itemBuilder,
  }) {
    final player = PlayerScope.read(context);
    final rows = SliverChildBuilderDelegate((context, index) {
      final detail = _pagedDetail ? _detailRow(index) : null;
      if (_pagedDetail && detail == null) return _missingCatalogRow(index);
      final track = detail != null
          ? displayDeviceTrack(detail.track!)
          : _allSongs
          ? _songs[index]
          : _tracks[index];
      if (track == null) return _missingSong(index);
      return PlayerSelector<bool?>(
        player: player,
        select: (p) {
          if (p.track != track) return null;
          if (_playlistDetail) {
            final current = _currentMember(p);
            if (current != null) {
              if ((_pagedDetail ? detail?.member : _playlistMembers[index])
                      ?.id !=
                  current) {
                return null;
              }
            } else if (_indexOf(track, null) != index) {
              return null;
            }
          }
          return p.playing;
        },
        builder: (context, playing) =>
            itemBuilder(context, index, track, playing),
      );
    }, childCount: _rowCount);
    // 可变行高会从首行累加到当前滚动位置。仅在单行收起和等待提交时需要它。
    if (_leave.key == null || _pagedDetail) {
      return SliverFixedExtentList(
        key: _trackList,
        itemExtent: TrackTile.extent,
        delegate: rows,
      );
    }
    return SliverVariedExtentList(
      key: _trackList,
      delegate: rows,
      itemExtentBuilder: (index, _) {
        if (index >= _tracks.length) return null;
        final member = index < _playlistMembers.length
            ? _playlistMembers[index]
            : null;
        return _leave.extentOf(member ?? _tracks[index].id, TrackTile.extent);
      },
    );
  }

  Widget _page(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final player = PlayerScope.read(context);
    final padding = MediaQuery.paddingOf(context);
    final status =
        _error ??
        (_loading
            ? l10n.loading
            : _limitedPlaylist
            ? _playlistCount(l10n, widget.entry!)
            : _total > 0 && _albumGrid
            ? l10n.libraryAlbumTotal(_total)
            : _total > 0 && (_groupList || _genreList || _playlistList)
            ? '${_scopeLabel(l10n)} · $_total'
            : _total > 0
            ? l10n.libraryTrackTotal(_total)
            : _root && _allSongs && _query.isEmpty && !_browse.filtered
            ? l10n.scanMusicOrChooseFolder
            : l10n.libraryNoEntries);
    final labels = {
      LocalCollectionKind.songs: l10n.tracks,
      LocalCollectionKind.albums: l10n.albums,
      LocalCollectionKind.artists: l10n.libraryArtists,
      LocalCollectionKind.bands: l10n.libraryBands,
      LocalCollectionKind.folders: l10n.folders,
      LocalCollectionKind.genres: l10n.libraryGenres,
      LocalCollectionKind.liked: l10n.libraryFavorites,
      LocalCollectionKind.playlists: l10n.playlists,
    };
    final homeTitle = switch (widget.initialKind) {
      LocalCollectionKind.recent => l10n.libraryRecentPlayback,
      LocalCollectionKind.added => l10n.recentlyAdded,
      LocalCollectionKind.frequent => l10n.mostPlayedTracks,
      _ => null,
    };
    final entry = widget.entry;
    final remote = ConnectedDevice.of(context).controller;
    final session = remote?.companion;
    final pc = remote?.connectedDevice;
    final canSend = session != null && pc?.canTransferSongs == true;
    final canCast =
        pc?.canControlPlayback == true && session?.phoneLibrary != null;
    final bottomSearch =
        _root &&
        (SettingsScope.maybeOf(context)?.flag('libraryBottomSearch') ?? false);
    final canPull = _root && !selecting && !_manualScan && !_starting;
    final groupHeight = math.max(
      76.0,
      MediaQuery.textScalerOf(context).scale(40) + 30,
    );
    Widget groupTile(BuildContext context, int i) {
      if (_showLiked) {
        if (i == 0) {
          return _slot(
            #liked,
            ListTile(
              leading: const SizedBox.square(
                dimension: 44,
                child: PlaylistCover(covers: [], radius: 10, favorites: true),
              ),
              title: Text(l10n.likedPlaylist),
              subtitle: Text(l10n.trackCount(_likedCount!)),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openLiked,
            ),
          );
        }
        i--;
      }
      final group = _pagedGroups ? _detailRow(i) : _entries[i];
      if (group == null) return _missingCatalogRow(i);
      return _slot(
        group.id,
        ListTile(
          leading: SizedBox.square(
            dimension: 44,
            child: CoverImage(
              CoverArt(group.id.hashCode, localTrackId: group.coverId),
            ),
          ),
          title: Text(
            group.title.isEmpty && _kind == LocalCollectionKind.folders
                ? l10n.libraryRootFolder
                : group.title.isEmpty && _kind == LocalCollectionKind.genres
                ? l10n.libraryUnknownGenre
                : group.title.isEmpty
                ? l10n.unknownTrack
                : group.title,
            maxLines: _pagedGroups ? 1 : null,
            overflow: _pagedGroups ? TextOverflow.ellipsis : null,
          ),
          subtitle: Text(
            [
              if (group.pinned) l10n.playlistHomePinned,
              if (group.folder.isNotEmpty) group.folder,
              if (group.id.startsWith('local:rule:')) l10n.playlistSmart,
              if (group.id.startsWith('files:')) l10n.playlistFileLists,
              if (group.subtitle.isNotEmpty) group.subtitle,
              l10n.trackCount(group.count),
            ].join(' · '),
            maxLines: _pagedGroups ? 1 : null,
            overflow: _pagedGroups ? TextOverflow.ellipsis : null,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(group),
          onLongPress: _playlistList && _canManagePlaylist(group)
              ? () => _playlistActions(group, fromList: true)
              : null,
        ),
      );
    }

    final content = CustomScrollView(
      controller: _scroll,
      physics: canPull ? const AlwaysScrollableScrollPhysics() : null,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (_root)
          _rootHeader(l10n, labels, bottomSearch)
        else if (_folderView)
          _folderHeader(l10n),
        if (selecting) _selectionHeader(_root || _folderView ? 0 : padding.top),
        SortGhosts.sliver(motion: _sortMotion),
        if (_root) ...[
          if (_kind == LocalCollectionKind.folders && remote != null)
            PcLibraryFolders(
              remote: remote,
              query: _query,
              library: widget.library,
            ),
          if (!_bandList || _audioDenied || _scanStartFailed)
            SliverToBoxAdapter(child: _rootStatus(l10n, status)),
        ] else if (_folderView)
          SliverToBoxAdapter(child: _folderSummary(l10n, status))
        else
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                selecting ? 0 : padding.top + 12,
                20,
                12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!selecting)
                    Row(
                      children: [
                        if (!_root)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 2),
                            child: EchoIconButton(
                              icon: Icons.chevron_left_rounded,
                              iconSize: 32,
                              label: l10n.back,
                              onTap: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                        Expanded(
                          child: Text(
                            _entryTitle ??
                                (widget.parent ==
                                            LocalCollectionParent.folder &&
                                        entry?.title.isEmpty == true
                                    ? l10n.libraryRootFolder
                                    : entry?.title) ??
                                homeTitle ??
                                l10n.localLibrary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.3,
                              color: c.fg,
                            ),
                          ),
                        ),
                        if (_canSelect && _rowCount > 0) _selectButton(l10n),
                        if (entry != null && _canManagePlaylist(entry))
                          EchoIconButton(
                            icon: Icons.more_horiz_rounded,
                            label: l10n.moreActions,
                            onTap: () => _playlistActions(entry),
                          ),
                        if (_scopedSongs && _choices.containsKey(_kind))
                          EchoIconButton(
                            label: l10n.libraryOriginalOrder,
                            icon: Icons.restore_rounded,
                            onTap: () {
                              _rememberOptions(_kind, null);
                              _reload();
                            },
                          ),
                        if (_allSongs ||
                            _albumGrid ||
                            _groupList ||
                            _playlistList ||
                            _scopedSongs)
                          LibraryBrowseButton(
                            options: _browse,
                            sorted:
                                (_scopedSongs && _choices.containsKey(_kind)) ||
                                _browse.sort != _defaultSort,
                            onTap: _browseOptions,
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  EchoSearchField(
                    controller: _search,
                    hint: l10n.searchWithin(_scopeLabel(l10n)),
                    onChanged: _onQueryChanged,
                    autofocus: widget.focusSearch,
                    maxLength: 256,
                  ),
                  if (_kind == LocalCollectionKind.playlists)
                    Wrap(
                      spacing: 12,
                      children: [
                        TextButton(
                          onPressed: () => editDevicePlaylist(context),
                          child: Text(l10n.newPlaylist),
                        ),
                        TextButton(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => const SmartPlaylistPage(),
                            ),
                          ),
                          child: Text(l10n.librarySmartList),
                        ),
                        TextButton(
                          onPressed: () => createFileList(context),
                          child: Text(l10n.libraryFileList),
                        ),
                        TextButton(
                          onPressed: () => importM3uPlaylist(context),
                          child: Text(l10n.playlistM3uImport),
                        ),
                      ],
                    ),
                  if (_audioDenied || _scanStartFailed)
                    _rootStatus(l10n, status)
                  else if (!selecting && !_blank(remote != null))
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: _statusText(status),
                    ),
                  // 重试与扫描失败说明出现、消失时展开收起。
                  Presence(
                    visible: _error != null,
                    child: TextButton(
                      onPressed: _reload,
                      child: Text(l10n.retry),
                    ),
                  ),
                  Presence(
                    visible: _scanError != null && _allSongs,
                    child: Text(scanFailureLabel(l10n, _scanError)),
                  ),
                ],
              ),
            ),
          ),
        if (_playlistList && widget.onSelectTrack == null)
          SliverToBoxAdapter(
            child: PlaylistSections(
              scope: _playlistScope,
              folder: _playlistFolder,
              onScope: (value) {
                if (_playlistScope == value) return;
                _playlistScope = value;
                _queryNow();
              },
              onFolder: () async {
                final value = await choosePlaylistFolder(
                  context,
                  editing: false,
                );
                if (!mounted || value == null) return;
                _playlistFolder = value == '/' ? null : value;
                _queryNow();
              },
            ),
          ),
        if (!selecting &&
            widget.onSelectTrack == null &&
            _total > 0 &&
            (_playlistDetail || _kind == LocalCollectionKind.liked))
          SliverToBoxAdapter(
            child: PlaylistPlaybackBar(
              onAction: _queueBusy || _loading
                  ? null
                  : (action) => _queuePlaylist(
                      _playlistDetail ? entry!.id : 'local:liked',
                      action,
                      fromList: false,
                    ),
            ),
          ),
        if (_bandList)
          BandBrowser(
            query: _query,
            revision: _bandRevision,
            controller: _scroll,
            onClear: () {
              _search.clear();
              _queryNow();
            },
            onArtist: (context, name) =>
                openDeviceArtistNamed(context, widget.library, name),
            onOpen: (row) {
              final entry = row.deviceEntry;
              openDeviceArtist(
                context,
                library: widget.library,
                entry: entry,
                bandNames: row.names,
                settings: deviceCollectionSettings(
                  LocalCollectionParent.artist,
                  entry,
                  bandNames: row.names,
                ),
              );
            },
          ),
        if (_artistAlbums case final albums?)
          SliverToBoxAdapter(
            child: ArtistAbout(
              name: entry!.title,
              albums: albums,
              heading: (context, portrait) => portrait == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SizedBox.square(
                        dimension: 112,
                        child: ClipOval(
                          child: ArtistPortrait(
                            source: portrait,
                            fallback: CoverImage(
                              CoverArt(
                                entry.id.hashCode,
                                localTrackId: entry.coverId,
                              ),
                              radius: 0,
                              border: false,
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        if (_albumGrid)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            sliver: artworkGrid(
              gridKey: _catalogList,
              mainAxisSpacing: 16,
              crossAxisSpacing: 10,
              childAspectRatio: .7,
              captionHeight: AlbumTile.captionHeight(context),
              delegate: SliverChildBuilderDelegate((context, i) {
                final page = _pagedAlbums ? _albumPages[i ~/ _albumSize] : null;
                if (_pagedAlbums && page == null) {
                  return _missingCatalogRow(i, grid: true);
                }
                final album = _pagedAlbums
                    ? page!.elementAtOrNull(i % _albumSize)
                    : _albums[i];
                if (album == null) return const SizedBox.shrink();
                final tag = ('album-device', album.id);
                return _slot(
                  album.id ?? (album.title, album.artist),
                  AlbumTile(
                    album: album,
                    heroTag: tag,
                    onTap: () => _openAlbum(album, tag),
                    onLongPress: () => showAlbumActions(
                      context,
                      catalog: _albumCatalog,
                      source: DeviceAlbumCatalog.source,
                      album: album,
                    ),
                  ),
                );
              }, childCount: _pagedAlbums ? _total : _albums.length),
            ),
          ),
        if (_pagedGroups)
          SliverFixedExtentList.builder(
            key: _catalogList,
            itemExtent: groupHeight,
            itemCount: _total + (_showLiked ? 1 : 0),
            itemBuilder: groupTile,
          )
        else
          SliverList.builder(
            itemCount: _entries.length + (_showLiked ? 1 : 0),
            itemBuilder: groupTile,
          ),
        ListenableBuilder(
          listenable: _leave,
          builder: (context, _) => _trackSliver(
            itemBuilder: (context, index, track, playing) {
              final member = _pagedDetail
                  ? _detailRow(index)?.member
                  : _playlistMembers.elementAtOrNull(index);
              final key = member ?? track.id;
              if (selecting) {
                final on = selected.containsKey(key);
                return _slot(
                  key,
                  TrackTile(
                    track: track,
                    isCurrent: playing != null,
                    playing: playing == true,
                    rightPadding: 4,
                    onTap: () {
                      if (_selectionBusy) return;
                      setState(() {
                        if (on) {
                          selected.remove(key);
                        } else {
                          selected[key] = track.id;
                          _selectedTracks[track.id] = track;
                        }
                      });
                    },
                    trailing: SelectMark(selected: on),
                  ),
                );
              }
              return _slot(
                key,
                _leave.wrap(
                  key,
                  TrackTile.extent,
                  TrackTile(
                    track: track,
                    isCurrent: playing != null,
                    playing: playing == true,
                    subtitle: widget.onSelectTrack != null
                        ? Text(
                            [
                              track.artist,
                              track.folder,
                              track.quality.codec,
                            ].where((s) => s.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () => _play(track, index),
                    onLongPress: _canSelect
                        ? () => _selectFrom(track, key)
                        : null,
                    onMore: widget.onSelectTrack != null
                        ? null
                        : () => showTrackMenu(
                            context,
                            track: track,
                            source: LibrarySource(
                              id: 'device',
                              name: l10n.local,
                              kind: SourceKind.device,
                              trackCount: _total,
                            ),
                            catalog: track.id.startsWith('file:')
                                ? null
                                : _albumCatalog,
                            onHide: track.id.startsWith('file:')
                                ? null
                                : () => hideDeviceTrack(context, track),
                            onVersions: track.id.startsWith('file:')
                                ? null
                                : () => selectVersion(context, track),
                            // 「收藏」列表里取消收藏：这一行收起后离开列表。
                            onFavorite: _kind == LocalCollectionKind.liked
                                ? () async {
                                    await afterSheetCloses(this.context);
                                    if (!mounted) return;
                                    await _leave.remove(
                                      this.context,
                                      key,
                                      () async =>
                                          await toggleDeviceFavorite(
                                            this.context,
                                            track.id,
                                          ) ==
                                          false,
                                    );
                                  }
                                : () async {
                                    await toggleDeviceFavorite(
                                      context,
                                      track.id,
                                    );
                                  },
                            onPlaylist: () async {
                              await chooseDevicePlaylist(context, [track.id]);
                            },
                            onShare: () => _linkAction(
                              () => shareDeviceAudio(context, track.id),
                            ),
                            onSendTrack:
                                canSend && !track.id.startsWith('file:')
                                ? () => _linkAction(
                                    () => sendLocalTrack(
                                      context,
                                      remote!,
                                      track.id,
                                      expectedSession: session,
                                    ),
                                  )
                                : null,
                            onCastTrack:
                                canCast && !track.id.startsWith('file:')
                                ? () => _linkAction(() async {
                                    await castLocalTrack(
                                      context,
                                      remote!,
                                      track.id,
                                      expectedSession: session,
                                    );
                                  })
                                : null,
                            onRemoveFromPlaylist:
                                entry?.editable == true && member != null
                                ? () => _leave.remove(
                                    this.context,
                                    key,
                                    () => removeDevicePlaylistTrack(
                                      this.context,
                                      entry!.id,
                                      member,
                                    ),
                                  )
                                : _fileList
                                ? () => _leave.remove(
                                    this.context,
                                    key,
                                    () => removeFilePlaylistTrack(
                                      this.context,
                                      entry!.id,
                                      track.id,
                                    ),
                                  )
                                : null,
                          ),
                  ),
                ),
              );
            },
          ),
        ),
        if (!_bandList)
          if (_emptyState(l10n, remote != null) case final empty?)
            empty.sliver(),
        if (_next case final offset?)
          if (_error != null)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton(
                  onPressed: () => _load(more: offset),
                  child: Text(l10n.retry),
                ),
              ),
            )
          else if (_loading)
            const SliverToBoxAdapter(child: SizedBox(height: 52))
          else
            SliverPageLoader(
              key: ValueKey((_generation, offset)),
              load: () {
                if (!_position.restoring && _error == null) {
                  unawaited(_load(more: offset));
                }
              },
            ),
        // 键盘高度只由这一小块订阅：键盘升降的每一帧不重建整页。
        SliverToBoxAdapter(
          child: Builder(
            builder: (context) => SizedBox(
              height:
                  padding.bottom + MediaQuery.viewInsetsOf(context).bottom + 12,
            ),
          ),
        ),
      ],
    );
    final list = _root
        ? LibraryRefresh(
            onRefresh: canPull ? _scanDevice : null,
            headerHeight: _bar,
            onSearch: bottomSearch && !selecting ? _toggleSearch : null,
            searchOpen: _searchOpen,
            child: content,
          )
        : content;
    // 多选时只隐藏浮钮，保留滚动列表和长按时所在的位置。
    final showJump = !selecting && _rowCount > 0;
    return Stack(
      children: [
        list,
        if (_virtualSongs || _pagedAlbums || _pagedGroups || _pagedDetail)
          ValueListenableBuilder<bool>(
            valueListenable: _searchOpen,
            builder: (context, searching, _) {
              final top =
                  padding.top +
                  (_root ? _bar : 0) +
                  (_root && _scanning ? _scanRow : 0) +
                  (_root && searching ? _searchRow : 0) +
                  (selecting ? 48 : 0);
              return Positioned(
                right: 0,
                top: top + 12,
                bottom:
                    padding.bottom +
                    MediaQuery.viewInsetsOf(context).bottom +
                    12,
                child: DeviceSongScrollbar(
                  key: ValueKey(_generation),
                  scroll: _scroll,
                  list: _pagedAlbums || _pagedGroups
                      ? _catalogList
                      : _trackList,
                  itemExtent: _pagedGroups ? groupHeight : TrackTile.extent,
                  leading: _showLiked ? 1 : 0,
                  label: _scopeLabel(l10n),
                  count: _total,
                  topInset: top,
                ),
              );
            },
          ),
        if (_failedGap case final failed?)
          Center(
            child: ListenableBuilder(
              listenable: _scroll,
              builder: (context, child) {
                if (!_scroll.hasClients) return const SizedBox.shrink();
                final first = (_scroll.offset / TrackTile.extent).floor();
                final rows =
                    (_scroll.position.viewportDimension / TrackTile.extent)
                        .ceil();
                // 首个未命中的下标可能在预加载区。只在屏内有缺行时显示一个重试入口。
                for (var i = first; i <= first + rows && i < _rowCount; i++) {
                  if (i >= 0 &&
                      (failed - i).abs() < DeviceSongWindow.pageSize &&
                      _songs[i] == null) {
                    return child!;
                  }
                }
                return const SizedBox.shrink();
              },
              child: FilledButton.tonal(
                onPressed: () => setState(() => _failedGap = null),
                child: Text(l10n.retry),
              ),
            ),
          ),
        // 键盘高度和搜索开关只由浮钮这一块订阅。
        if (showJump)
          PlayerSelector<(Track?, int?)>(
            player: player,
            select: (p) => (p.track, _currentMember(p)),
            builder: (context, value) {
              final (current, member) = value;
              final index = current == null ? -1 : _indexOf(current, member);
              return ValueListenableBuilder<bool>(
                valueListenable: _searchOpen,
                builder: (context, searching, _) {
                  final bottom =
                      padding.bottom + MediaQuery.viewInsetsOf(context).bottom;
                  return Positioned(
                    right: 14,
                    bottom: bottom + 12,
                    child: ListJumpButtons(
                      scroll: _scroll,
                      list: _trackList,
                      itemExtent: TrackTile.extent,
                      current: index < 0 ? null : index,
                      reveal:
                          index < 0 &&
                              current != null &&
                              (_next != null ||
                                  _virtualSongs ||
                                  _pagedDetail ||
                                  _allSongs && _songs.hasGaps)
                          ? _revealCurrent
                          : null,
                      topInset:
                          padding.top +
                          (_root || _folderView ? _bar : 0) +
                          (_root && _scanning ? _scanRow : 0) +
                          (searching && (_root || _folderView)
                              ? _searchRow
                              : 0),
                      bottomInset: bottom,
                    ),
                  );
                },
              );
            },
          ),
      ],
    );
  }
}
