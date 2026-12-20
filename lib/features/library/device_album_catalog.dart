import 'package:echo_platform/echo_platform.dart';

import 'device_track.dart';
import 'playlist.dart';
import 'track.dart';

/// 本机曲库的专辑来源：专辑页通过它从 Room 读取专辑曲目与同艺人专辑。
///
/// 曲目和歌单仍由本机曲库页分页读取，所以 [tracksOf]、[playlistsOf] 为空。
final class DeviceAlbumCatalog implements LibraryCatalog, AsyncAlbumCatalog {
  DeviceAlbumCatalog(this.library);

  final LocalMusicLibrary library;

  static const source = LibrarySource(
    id: 'device',
    name: '',
    kind: SourceKind.device,
    trackCount: 0,
  );

  static const _cacheLimit = 16;
  // Map literals keep insertion order, so the first key is the oldest.
  final _tracks = <String, List<Track>>{};

  @override
  List<LibrarySource> get sources => const [source];

  @override
  List<Track> tracksOf(LibrarySource source) => const [];

  @override
  List<Track> albumTracks(LibrarySource source, Album album) =>
      _tracks[album.id] ?? const [];

  @override
  List<Playlist> playlistsOf(LibrarySource source) => const [];

  @override
  Future<List<Track>> loadAlbumTracks(LibrarySource source, Album album) async {
    final id = (await resolve(album))?.id;
    if (id == null) return const [];
    final rows = await library.albumTracks(id);
    final tracks = List<Track>.unmodifiable(rows.map(displayDeviceTrack));
    _tracks.remove(id);
    _tracks[id] = tracks;
    if (_tracks.length > _cacheLimit) _tracks.remove(_tracks.keys.first);
    return tracks;
  }

  /// 优先使用曲目所属专辑键。旧缓存只有名字时，不猜测同名的其他发行版本。
  Future<Album?> resolve(Album album) async {
    if (album.id?.isNotEmpty == true) return album;
    final lead = album.lead;
    if (lead.albumId?.isNotEmpty == true) {
      return Album(
        id: lead.albumId,
        title: album.title,
        artist: lead.albumArtist ?? album.artist,
        lead: lead,
        year: album.year,
      );
    }
    if (album.title.isEmpty) return null;
    final page = await library.albums(query: album.title, limit: 20);
    final owner = lead.albumArtist ?? album.artist;
    final matches = page.albums.where(
      (row) => row.title == album.title && row.albumArtist == owner,
    );
    final exact = matches.where((row) => row.lead?.id == lead.id).firstOrNull;
    final match =
        exact ??
        (matches.length == 1 && page.nextOffset == null
            ? matches.single
            : null);
    if (match == null) return null;
    return Album(
      id: match.id,
      title: match.title,
      artist: match.albumArtist,
      lead: lead,
      year: match.year ?? album.year,
    );
  }

  @override
  Future<List<Album>> loadMoreAlbums(LibrarySource source, Album album) async {
    if (album.artist.isEmpty) return const [];
    final page = await library.albums(albumArtist: album.artist, limit: 30);
    return [
      for (final row in page.albums)
        if (row.id != album.id) ?displayDeviceAlbum(row),
    ];
  }
}

/// 把本机专辑摘要转成专辑格与专辑页用的 [Album]。没有代表曲目时返回空。
Album? displayDeviceAlbum(LocalMusicAlbum album) {
  final lead = album.lead;
  if (lead == null) return null;
  return Album(
    id: album.id,
    title: album.title,
    artist: album.albumArtist,
    lead: displayDeviceTrack(lead),
    year: album.year,
  );
}
