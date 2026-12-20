import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/page_surface.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'artist_page.dart';
import 'artist_wall.dart';
import 'device_album_catalog.dart';
import 'device_track.dart';
import 'library_browse.dart';
import 'track.dart';

/// 本机艺人页读取的曲目上限，超出部分不进艺人页。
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
    if (context.mounted)
      showEchoToast(context, context.l10n.libraryActionFailed);
  }
}

/// 本机艺人与样例、PC 曲库共用 [ArtistPage]。先从 Room 读完曲目和专辑键再推入，
/// 页面滑入时内容已经齐全，不会在转场中途跳动。
Future<void> openDeviceArtist(
  BuildContext context, {
  required LocalMusicLibrary library,
  required LocalCollectionEntry entry,
  RouteSettings? settings,
}) async {
  if (_opening) return;
  _opening = true;
  final navigator = Navigator.of(context);
  final failed = context.l10n.libraryActionFailed;
  try {
    final artist = await loadDeviceArtist(library, entry);
    if (!navigator.mounted) return;
    if (artist == null) {
      if (context.mounted) showEchoToast(context, failed);
      return;
    }
    unawaited(
      navigator.push(
        CupertinoPageRoute<void>(
          settings: settings,
          builder: (_) => _page(library, artist),
        ),
      ),
    );
  } on Exception catch (error) {
    debugPrint('device artist load failed: $error');
    if (context.mounted) showEchoToast(context, failed);
  } finally {
    _opening = false;
  }
}

var _opening = false;

Widget _page(LocalMusicLibrary library, ArtistSummary artist) => ArtistPage(
  catalog: DeviceAlbumCatalog(library),
  source: DeviceAlbumCatalog.source,
  artist: artist,
);

/// 页面记忆恢复时用：没有转场，读完直接换成艺人页。
class DeviceArtistLoader extends StatefulWidget {
  const DeviceArtistLoader({
    super.key,
    required this.library,
    required this.entry,
  });

  final LocalMusicLibrary library;
  final LocalCollectionEntry entry;

  @override
  State<DeviceArtistLoader> createState() => _DeviceArtistLoaderState();
}

class _DeviceArtistLoaderState extends State<DeviceArtistLoader> {
  late final _artist = loadDeviceArtist(widget.library, widget.entry);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _artist,
    builder: (context, snapshot) => switch (snapshot.data) {
      final artist? => _page(widget.library, artist),
      _ => const PageSurface(child: SizedBox.expand()),
    },
  );
}

/// 读取艺人的全部曲目（上限 [_trackLimit]），并把专辑对上 Room 专辑键，
/// 艺人页里点专辑能打开本机专辑页。没有曲目时返回 null。
Future<ArtistSummary?> loadDeviceArtist(
  LocalMusicLibrary library,
  LocalCollectionEntry entry,
) async {
  const collections = LocalCollections();
  Future<({int total, List<LocalCollectionEntry> entries})> page(int n) =>
      collections.page(
        LocalCollectionKind.songs,
        page: n,
        parent: LocalCollectionParent.artist,
        parentId: entry.id,
      );
  final first = await page(1);
  final size = first.entries.length;
  final rows = [...first.entries];
  if (size > 0 && first.total > size) {
    final last = (first.total.clamp(0, _trackLimit) + size - 1) ~/ size;
    final rest = await Future.wait([for (var n = 2; n <= last; n++) page(n)]);
    for (final r in rest) {
      rows.addAll(r.entries);
    }
  }
  final group = BrowseGroup(entry.title);
  for (final row in rows) {
    if (row.track case final track?) {
      group.tracks.add(displayDeviceTrack(track));
    }
    if (group.tracks.length >= _trackLimit) break;
  }
  if (group.tracks.isEmpty) return null;
  return ArtistSummary(
    group,
    albums: await _keyedAlbums(library, entry.title, group.tracks),
  );
}

/// 曲目里出现的专辑按出现顺序，尽量换成带 Room 键的本机专辑。
/// 对不上的保留按名字归组的专辑，本机专辑页会再按名字查一次。
Future<List<Album>> _keyedAlbums(
  LocalMusicLibrary library,
  String artist,
  List<Track> tracks,
) async {
  final grouped = albumsOf(tracks);
  if (grouped.every((album) => album.id != null)) return grouped;
  final keyed = <String, Album>{};
  void take(Iterable<LocalMusicAlbum> rows, Album want) {
    if (want.id != null) return;
    for (final row in rows) {
      if (row.title != want.title) continue;
      final album = displayDeviceAlbum(row);
      if (album == null) continue;
      final owner = want.lead.albumArtist ?? want.lead.artist;
      if (row.albumArtist == owner) {
        keyed[_key(want)] = album;
      }
    }
  }

  try {
    final own = await library.albums(albumArtist: artist, limit: 200);
    for (final want in grouped) {
      take(own.albums, want);
    }
    final missing = grouped
        .where((a) => a.id == null && !keyed.containsKey(_key(a)))
        .take(24);
    await Future.wait([
      for (final want in missing)
        library
            .albums(query: want.title, limit: 20)
            .then((page) => take(page.albums, want)),
    ]);
  } on Exception catch (error) {
    debugPrint('device artist albums failed: $error');
  }
  // 同一张本机专辑可能被不同的曲目艺人名对上两次，只留一份。
  return <Album>{
    for (final a in grouped) a.id == null ? (keyed[_key(a)] ?? a) : a,
  }.toList();
}

String _key(Album album) => '${album.title}\u0000${album.artist}';
