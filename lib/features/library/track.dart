import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import 'playlist.dart';
import '../../l10n/localization.dart';

enum QualityTier { lossy, lossless, hiRes, dsd }

String dsdFamilyLabel(int? sampleRateHz) {
  if (sampleRateHz == null || sampleRateHz <= 0) return 'DSD';
  for (final clock in const [44100, 48000]) {
    final ratio = sampleRateHz ~/ clock;
    if (sampleRateHz % clock == 0 &&
        ratio >= 32 &&
        (ratio & (ratio - 1)) == 0) {
      return 'DSD$ratio';
    }
  }
  return 'DSD';
}

@immutable
class AudioQuality {
  const AudioQuality.lossless(this.codec, {this.mqa = false})
    : spec = '',
      tier = QualityTier.lossless;
  const AudioQuality.hiRes(this.spec, {this.codec = 'FLAC'})
    : mqa = false,
      tier = QualityTier.hiRes;
  const AudioQuality.dsd(this.spec)
    : codec = 'DSD',
      mqa = false,
      tier = QualityTier.dsd;
  const AudioQuality.lossy(this.codec, this.spec, {this.mqa = false})
    : tier = QualityTier.lossy;

  final String codec;

  /// 位深/采样率或码率，例如 `24/96`、`DSD64`、`256k`。
  final String spec;
  final QualityTier tier;
  final bool mqa;

  String get badge => mqa
      ? 'MQA'
      : switch (tier) {
          QualityTier.lossless => codec,
          QualityTier.hiRes || QualityTier.dsd => spec,
          QualityTier.lossy => '$codec $spec'.trim(),
        };
}

@immutable
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.quality,
    required this.cover,
    required this.indexKey,
    this.folder = '',
    this.genre = '',
    this.albumArtist,
    this.albumId,
    this.composer,
    this.fileName,
    this.sizeBytes,
    this.favorite = false,
    this.rating = 0,
    this.sampleRateHz,
    this.channelCount,
    this.dsdContainer,
    this.playCount = 0,
    this.year,
    this.trackNumber,
    this.discNumber,
  });

  final String id;
  final String title, artist, album;
  final Duration duration;
  final AudioQuality quality;
  final CoverArt cover;

  /// 首字母索引键（中文取拼音首字母），A–Z 或 `#`。
  final String indexKey;
  final String folder;

  /// 标签里的流派，没有时为空。
  final String genre;
  final String? albumArtist, albumId, composer, fileName;
  final int? sizeBytes;
  final bool favorite;
  final int rating;
  final int? sampleRateHz, channelCount;
  final String? dsdContainer;
  final int playCount;

  /// 发行年份，标签里没有时为空。
  final int? year;

  /// 标签里的音轨号与碟号，没有时为空。
  final int? trackNumber, discNumber;

  @override
  bool operator ==(Object other) => other is Track && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

@immutable
class Album {
  const Album({
    required this.title,
    required this.artist,
    required this.lead,
    this.id,
    int? year,
  }) : _year = year;
  final String title, artist;

  /// 专辑的代表曲目，决定封面、年份和规格标签。
  final Track lead;

  /// 曲库自己的专辑键。同名同艺人的两张专辑靠它区分；样例曲库按名字归组，为空。
  final String? id;
  final int? _year;

  int? get year => _year ?? lead.year;

  @override
  bool operator ==(Object other) =>
      other is Album &&
      other.id == id &&
      other.title == title &&
      other.artist == artist;
  @override
  int get hashCode => Object.hash(id, title, artist);
}

/// 按出现顺序把曲目归成专辑；同名专辑按艺人区分。
List<Album> albumsOf(Iterable<Track> tracks) {
  final seen = <Album>{};
  for (final t in tracks) {
    seen.add(
      Album(
        id: t.albumId,
        title: t.album,
        artist: t.albumId == null ? t.artist : t.albumArtist ?? t.artist,
        lead: t,
      ),
    );
  }
  return seen.toList();
}

enum SourceKind { device, pc }

/// 曲库来源。设备身份、曲库来源与播放输出分开建模，这里只表达「歌从哪里来」。
@immutable
class LibrarySource {
  const LibrarySource({
    required this.id,
    required this.name,
    required this.kind,
    required this.trackCount,
  });
  final String id, name;
  final SourceKind kind;
  final int trackCount;

  String displayName(AppLocalizations l10n) =>
      kind == SourceKind.device ? l10n.local : name;
}

abstract interface class LibraryCatalog {
  List<LibrarySource> get sources;

  /// 按索引键排好序的曲目。真实实现应分页返回。
  List<Track> tracksOf(LibrarySource source);

  /// 该来源里属于 [album] 的曲目，按碟号、音轨号排好。
  List<Track> albumTracks(LibrarySource source, Album album);

  /// 该来源上的歌单，「我喜欢」在最前，其余按最近修改排列。
  List<Playlist> playlistsOf(LibrarySource source);
}

/// 能新建和编辑歌单的曲库。
///
/// 按来源判断：Echo Link 目前只提供电脑歌单的读取，电脑来源返回 false，
/// 页面就不显示新建和编辑入口。歌单按 ID 认，传入的可以是改动前读到的那份。
abstract interface class PlaylistAuthoring {
  /// 歌单新建、删除或内容变化后通知，页面据此重读 [LibraryCatalog.playlistsOf]。
  Listenable get playlistChanges;

  bool canCreatePlaylist(LibrarySource source);

  /// 新建一个空歌单并返回，之后 [LibraryCatalog.playlistsOf] 里能读到它。
  Future<Playlist> createPlaylist(LibrarySource source, String name);

  /// 能否加歌、移除、排序、重命名和删除。「我喜欢」由收藏生成，不能编辑。
  bool canEdit(LibrarySource source, Playlist playlist);

  /// 把 [tracks] 按顺序追加到歌单末尾，已在歌单里的跳过。返回新加入的首数。
  /// 「我喜欢」也能加入，等同收藏。
  Future<int> addToPlaylist(
    LibrarySource source,
    Playlist playlist,
    List<Track> tracks,
  );

  /// 把 [tracks] 移出歌单。返回实际移除的首数。
  Future<int> removeFromPlaylist(
    LibrarySource source,
    Playlist playlist,
    List<Track> tracks,
  );

  /// 把第 [from] 首挪到第 [to] 首的位置，其余顺延。
  Future<void> movePlaylistTrack(
    LibrarySource source,
    Playlist playlist,
    int from,
    int to,
  );

  Future<void> renamePlaylist(
    LibrarySource source,
    Playlist playlist,
    String name,
  );

  Future<void> deletePlaylist(LibrarySource source, Playlist playlist);
}

/// 专辑内容要异步读取的曲库，例如 Android 本机的 Room。
///
/// 专辑页先显示 [LibraryCatalog.albumTracks] 已有的结果，再用这里读到的替换。
abstract interface class AsyncAlbumCatalog {
  /// 按碟号、音轨号排好的曲目。
  Future<List<Track>> loadAlbumTracks(LibrarySource source, Album album);

  /// 同一专辑艺人的其他专辑，不含 [album] 本身。
  Future<List<Album>> loadMoreAlbums(LibrarySource source, Album album);
}

String formatDuration(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// 专辑总长，例如「42 分钟」「1 小时 12 分钟」。
String formatSpan(Duration d, AppLocalizations l10n) =>
    l10n.formatMinutes((d.inSeconds / 60).round());
