import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/page_activity.dart';
import '../../design/page_surface.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../bands/band_directory.dart' show conflictsFor;
import '../player/player_controller.dart';
import 'artist_page.dart';
import 'artist_wall.dart';
import 'device_album_catalog.dart';
import 'device_library_page.dart';
import 'device_track.dart';
import 'library_browse.dart';
import 'track.dart';
import 'track_search_page.dart';

/// 大型艺人只读概览，全部曲目和搜索按需查询。乐队匹配仍沿用别名查询。
const _trackLimit = 2000;

Future<void> openDeviceArtistNamed(
  BuildContext context,
  LocalMusicLibrary library,
  String name,
) async {
  final target = name.trim().toLowerCase();
  if (target.isEmpty) return;
  try {
    final result = await const LocalCollections().page(
      LocalCollectionKind.artists,
      query: name.trim(),
    );
    if (!context.mounted) return;
    final match = result.entries
        .where((row) => row.title.trim().toLowerCase() == target)
        .firstOrNull;
    if (match == null) {
      showEchoToast(context, context.l10n.noTracksByArtist(name));
      return;
    }
    await openDeviceArtist(context, library: library, entry: match);
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }
}

/// 列表、搜索和页面恢复共用同一个入口，第一批曲目就绪即可浏览和点播。
Future<void> openDeviceArtist(
  BuildContext context, {
  required LocalMusicLibrary library,
  required LocalCollectionEntry entry,
  RouteSettings? settings,
  List<String>? bandNames,
}) async {
  if (ModalRoute.isCurrentOf(context) == false) return;
  final route = CupertinoPageRoute<void>(
    settings: settings,
    builder: (_) => DeviceArtistLoader(
      library: library,
      entry: entry,
      bandNames: bandNames,
    ),
  );
  unawaited(Navigator.of(context).push(route));
}

class DeviceArtistLoader extends StatefulWidget {
  const DeviceArtistLoader({
    super.key,
    required this.library,
    required this.entry,
    this.bandNames,
  });

  final LocalMusicLibrary library;
  final LocalCollectionEntry entry;
  final List<String>? bandNames;

  @override
  State<DeviceArtistLoader> createState() => _DeviceArtistLoaderState();
}

class _DeviceArtistLoaderState extends State<DeviceArtistLoader>
    with PageActivity {
  late var _catalog = DeviceAlbumCatalog(widget.library);
  late var _pages = _ArtistPages(widget.entry, widget.bandNames);
  ArtistSummary? _artist;
  bool _reading = false, _failed = false, _finished = false;
  bool _searchPending = false;
  bool _albumsPending = false;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    _route = ModalRoute.of(context);
    super.didChangeDependencies();
  }

  @override
  void didUpdateWidget(DeviceArtistLoader old) {
    super.didUpdateWidget(old);
    if (widget.entry.id == old.entry.id &&
        widget.library == old.library &&
        widget.bandNames == old.bandNames) {
      return;
    }
    _catalog = DeviceAlbumCatalog(widget.library);
    _pages = _ArtistPages(widget.entry, widget.bandNames);
    _artist = null;
    _reading = _failed = _finished = _searchPending = _albumsPending = false;
    if (pageActive) unawaited(_load());
  }

  @override
  void onPageActivityChanged(bool active) {
    if (!active) {
      _searchPending = false;
    } else if (!_failed && (!_finished || _albumsPending)) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (_reading || !pageActive) return;
    _reading = true;
    final pages = _pages;
    bool active() =>
        mounted && pageActive && pages == _pages && _route?.isActive != false;
    try {
      while (active() && pages.more) {
        if (_artist == null && pages.tracks.isNotEmpty) {
          setState(() => _artist = pages.summary());
          await WidgetsBinding.instance.endOfFrame;
          if (!active()) return;
        }
        await pages.readBatch();
        if (!active()) return;
        // 不为每一页重排专辑和重建已显示的行。先显示首页，随后成批追加。
        final shown = _artist?.tracks.length ?? 0;
        if (pages.more &&
            shown > 0 &&
            pages.tracks.length >= math.max(200, shown * 2)) {
          setState(() => _artist = pages.summary());
        }
      }
      if (!active()) return;
      if (!_finished) {
        setState(() {
          _artist = pages.summary();
          _finished = true;
          _albumsPending =
              _artist?.albums.any((album) => album.id == null) ?? false;
        });
      }
      if (_searchPending) {
        _searchPending = false;
        if (_route?.isCurrent != false && _artist != null) _search();
      }
      // 旧索引没有专辑键。先展示完整曲目并允许搜索，再按批补齐专辑键。
      if (_albumsPending && active()) {
        final albums = await _keyedAlbums(
          widget.library,
          widget.entry.title,
          pages.tracks,
          active: active,
        );
        if (!active()) return;
        _albumsPending = false;
        setState(() => _artist = pages.summary(albums: albums));
      }
    } on Exception {
      if (active()) {
        setState(() {
          _artist = pages.summary();
          _failed = true;
          _searchPending = false;
        });
      }
    } finally {
      if (pages == _pages) _reading = false;
    }
  }

  void _retry() {
    if (_reading) return;
    setState(() {
      if (_artist == null) {
        _pages = _ArtistPages(widget.entry, widget.bandNames);
      }
      _failed = _finished = false;
    });
    unawaited(_load());
  }

  void _search() {
    if (_pages.hasFullList) {
      _showTracks(search: true);
      return;
    }
    if (!_finished) {
      setState(() => _searchPending = true);
      if (_failed) _retry();
      return;
    }
    final artist = _artist!;
    openTrackSearch(
      context,
      artist.displayName(context.l10n),
      artist.tracks,
      DeviceAlbumCatalog.source,
    );
  }

  void _showTracks({bool search = false}) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => DeviceLibraryPage(
          library: widget.library,
          parent: LocalCollectionParent.artist,
          entry: widget.entry,
          focusSearch: search,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final artist = _artist;
    if (artist != null) {
      return ArtistPage(
        key: ValueKey(widget.entry.id),
        catalog: _catalog,
        source: DeviceAlbumCatalog.source,
        artist: artist,
        fromBand: widget.bandNames != null,
        onAllTracks: _pages.hasFullList ? _showTracks : null,
        totalTracks: _pages.total,
        onPlayTrack: (index) =>
            _pages.play(PlayerScope.read(context), artist.tracks, index),
        onSearch: _search,
        searchPending: _searchPending,
        onRetry: _failed ? _retry : null,
        loading: !_finished && !_failed,
      );
    }
    final l = context.l10n;
    return PageSurface(
      child: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: EchoIconButton(
                icon: Icons.chevron_left_rounded,
                label: l.back,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
            Expanded(
              child: _failed || _finished
                  ? EchoEmptyState(
                      title: _failed
                          ? l.localLibraryLoadFailed
                          : l.noTracksByArtist(widget.entry.title),
                      action: l.retry,
                      onAction: _retry,
                    )
                  : const Center(child: CircularProgressIndicator()),
            ),
          ],
        ),
      ),
    );
  }
}

/// 只提交连续的完整批次。失败后沿用已读页和游标，避免重复或乱序。
class _ArtistPages {
  _ArtistPages(this.entry, [this.bandNames, this.overview = true]);
  final bool overview;
  final LocalCollectionEntry entry;
  final List<String>? bandNames;
  final tracks = <Track>[];
  final _ends = <(int, int)>[];
  int total = 0;
  bool get hasFullList => overview && bandNames == null && total > 300;
  int _next = 1, _last = 1;
  bool get more => _next <= _last && tracks.length < _trackLimit;

  Future<void> readBatch() async {
    final end = math.min(_last, _next + 1);
    final pages = await Future.wait([
      for (var n = _next; n <= end; n++)
        const LocalCollections().page(
          LocalCollectionKind.songs,
          page: n,
          parent: LocalCollectionParent.artist,
          parentId: entry.id,
          bandNames: bandNames,
          bandConflicts: conflictsFor(bandNames),
        ),
    ]);
    for (final page in pages) {
      final size = page.entries.length;
      if (_next == 1) {
        total = page.total;
        _last = size == 0
            ? 0
            : hasFullList
            ? 1
            : (math.min(total, _trackLimit) + size - 1) ~/ size;
      }
      if (size == 0) {
        _last = _next - 1;
        break;
      }
      for (final row in page.entries) {
        if (row.track case final track?) tracks.add(displayDeviceTrack(track));
        if (tracks.length >= _trackLimit) break;
      }
      _ends.add((tracks.length, ++_next));
    }
  }

  ArtistSummary? summary({List<Album>? albums}) => tracks.isEmpty
      ? null
      : ArtistSummary(
          BrowseGroup(entry.title)..tracks.addAll(tracks),
          albums: albums,
        );

  /// 队列只截在完整页的边界，下一页由原生按同一艺人、同一顺序接续。
  void play(PlayerController player, List<Track> shown, int index) {
    final start = math.max(0, index - 50);
    final limit = math.min(shown.length, start + 200);
    final (end, cursor) = _ends.lastWhere(
      (r) => r.$1 <= limit && r.$1 > index,
      orElse: () => (shown.length, 0),
    );
    player.play(
      shown[index],
      queue: shown.sublist(start, end),
      startIndex: index - start,
      continuation: cursor > 0 && end < total
          ? {
              'kind': 'songs',
              'query': '',
              'parentKind': 'artist',
              'parentId': entry.id,
              'bandNames': ?bandNames,
              'bandConflicts': ?conflictsFor(bandNames),
              'cursor': cursor,
            }
          : null,
    );
  }
}

/// 需要一次取得完整结果的调用方沿用相同的分页上限和顺序。
Future<ArtistSummary?> loadDeviceArtist(
  LocalMusicLibrary library,
  LocalCollectionEntry entry,
) async {
  final pages = _ArtistPages(entry, null, false);
  while (pages.more) {
    await pages.readBatch();
  }
  if (pages.tracks.isEmpty) return null;
  return pages.summary(
    albums: await _keyedAlbums(library, entry.title, pages.tracks),
  );
}

/// 曲目里出现的专辑按出现顺序，尽量换成带 Room 键的本机专辑。
/// 对不上的保留按名字归组的专辑，本机专辑页会再按名字查一次。
Future<List<Album>> _keyedAlbums(
  LocalMusicLibrary library,
  String artist,
  List<Track> tracks, {
  bool Function()? active,
}) async {
  final grouped = albumsOf(tracks);
  if (grouped.every((album) => album.id != null)) return grouped;
  final keyed = <String, Album>{};
  void take(Iterable<LocalMusicAlbum> rows, Album want) {
    if (want.id != null) return;
    final owner = want.lead.albumArtist ?? want.lead.artist;
    final matches = rows.where(
      (row) => row.title == want.title && row.albumArtist == owner,
    );
    if (matches.length != 1) return;
    final album = displayDeviceAlbum(matches.single);
    if (album != null) keyed[_key(want)] = album;
  }

  try {
    final own = await library.albums(albumArtist: artist, limit: 200);
    for (final want in grouped) {
      take(own.albums, want);
    }
    final missing = grouped
        .where((a) => a.id == null && !keyed.containsKey(_key(a)))
        .take(24)
        .toList();
    for (var start = 0; start < missing.length; start += 2) {
      if (active?.call() == false) break;
      await Future.wait([
        for (final want in missing.skip(start).take(2))
          library
              .albums(query: want.title, limit: 20)
              .then((page) => take(page.albums, want)),
      ]);
    }
  } on Exception catch (error) {
    debugPrint('device artist albums failed: $error');
  }
  // 同一张本机专辑可能被不同的曲目艺人名对上两次，只留一份。
  return <Album>{
    for (final a in grouped) a.id == null ? (keyed[_key(a)] ?? a) : a,
  }.toList();
}

String _key(Album album) =>
    '${album.title}\u0000${album.lead.albumArtist ?? album.artist}';
