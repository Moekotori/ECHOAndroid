import 'dart:convert';

import '../../l10n/localization.dart';

import 'track.dart';

enum BrowseSort {
  title('Title', 'TitleDescending'),
  artist('Artist', 'ArtistDescending'),
  album('Album', 'AlbumDescending'),
  duration('DurationAscending', 'Duration'),
  year('YearAscending', 'YearDescending'),
  releaseDate('ReleaseDateAscending', 'ReleaseDateDescending'),
  format('Format', 'FormatDescending'),
  rate('SampleRateAscending', 'SampleRateDescending'),
  plays('LeastPlayed', 'FrequentlyPlayed'),
  folder('Folder', 'FolderDescending'),
  quality,
  size('SizeAscending', 'SizeDescending'),
  added('AddedOldest', 'AddedNewest'),
  modified('ModifiedOldest', 'RecentlyUpdated'),
  number('TrackNumber', 'TrackNumberDescending'),
  file('FileName', 'FileNameDescending'),
  genre('Genre', 'GenreDescending'),
  composer('Composer', 'ComposerDescending'),
  rating('RatingAscending', 'RatingDescending'),
  original,
  name,
  count;

  const BrowseSort([this.ascending, this.descending]);

  String label(AppLocalizations l10n) => switch (this) {
    title => l10n.trackTitle,
    artist => l10n.artist,
    album => l10n.albumTitle,
    duration => l10n.duration,
    year => l10n.releaseYear,
    releaseDate => l10n.releaseDate,
    format => l10n.fileFormat,
    rate => l10n.sampleRate,
    plays => l10n.playCount,
    folder => l10n.folders,
    quality => l10n.audioQuality,
    size => l10n.fileSize,
    added => l10n.libraryAddedTime,
    modified => l10n.modifiedTime,
    number => l10n.trackNumber,
    file => l10n.fileName,
    genre => l10n.genre,
    composer => l10n.composer,
    rating => l10n.rating,
    original => l10n.libraryOriginalOrder,
    name => l10n.name,
    count => l10n.numberOfTracks,
  };
  final String? ascending, descending;

  static const common = [
    title,
    artist,
    album,
    duration,
    year,
    format,
    rate,
    plays,
    folder,
  ];
  static const tracks = [...common, quality];
  static const deviceTracks = [
    ...common,
    releaseDate,
    size,
    added,
    modified,
    number,
    file,
    genre,
    composer,
    rating,
  ];
  static const albums = [album, artist, year, count, duration];
  static const deviceAlbums = [
    album,
    artist,
    year,
    releaseDate,
    count,
    duration,
  ];
  static const groups = [name, count, duration];
}

enum TrackLength {
  short(null, 179999),
  medium(180000, 299999),
  long(300000, null);

  const TrackLength(this.minMs, this.maxMs);

  String label(AppLocalizations l10n) => switch (this) {
    short => l10n.underThreeMinutes,
    medium => l10n.threeToFiveMinutes,
    long => l10n.fiveMinutesAndUp,
  };
  final int? minMs, maxMs;

  bool matches(Duration duration) =>
      (minMs == null || duration.inMilliseconds >= minMs!) &&
      (maxMs == null || duration.inMilliseconds <= maxMs!);
}

const libraryFormats = [
  'FLAC',
  'MP3',
  'AAC',
  'ALAC',
  'WAV',
  'DSD',
  'M4A',
  'AIFF',
  'APE',
  'WavPack',
  'OGG',
  'OPUS',
  'TAK',
  'TTA',
  'WMA',
  'CAF',
  'MPC',
  'W64',
  'AC3',
  'DTS',
];

/// The sheet edits a detached draft. Results keep their applied options until Apply.
class LibraryBrowse {
  LibraryBrowse(this.sort);
  LibraryBrowse.copy(LibraryBrowse from)
    : sort = from.sort,
      descending = from.descending,
      favorites = from.favorites,
      length = from.length {
    formats.addAll(from.formats);
  }
  static LibraryBrowse? recall(String? raw) {
    if (raw == null) return null;
    try {
      if (jsonDecode(raw) case {
        'sort': final String name,
        'descending': final bool descending,
        'favorites': final bool favorites,
        'length': final String? length,
        'formats': final List formats,
      }) {
        final sort = BrowseSort.values
            .where((sort) => sort.name == name)
            .firstOrNull;
        if (sort == null) return null;
        return LibraryBrowse(sort)
          ..descending = descending
          ..favorites = favorites
          ..length = TrackLength.values
              .where((value) => value.name == length)
              .firstOrNull
          ..formats.addAll(
            formats.whereType<String>().where(libraryFormats.contains),
          );
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String snapshot() => jsonEncode({
    'sort': sort.name,
    'descending': descending,
    'favorites': favorites,
    'length': length?.name,
    'formats': formats.toList(),
  });

  BrowseSort sort;
  bool descending = false, favorites = false;
  TrackLength? length;
  final formats = <String>{};

  LibraryBrowse withoutFilters() =>
      LibraryBrowse(sort)..descending = descending;

  int get activeFilters =>
      (favorites ? 1 : 0) +
      (formats.isEmpty ? 0 : 1) +
      (length == null ? 0 : 1);

  bool get filtered => favorites || formats.isNotEmpty || length != null;

  Map<String, Object?> toNative() => {
    'sort': descending ? sort.descending! : sort.ascending!,
    ...nativeFilters,
  };

  Map<String, Object?> get nativeFilters => {
    if (favorites) 'favorites': true,
    if (formats.isNotEmpty)
      'formats': [
        for (final format in formats)
          format == 'WavPack'
              ? format
              : format[0] + format.substring(1).toLowerCase(),
      ],
    'minDurationMs': ?length?.minMs,
    'maxDurationMs': ?length?.maxMs,
  };

  bool matches(Track track) =>
      (!favorites || track.favorite) &&
      (formats.isEmpty || formats.contains(track.quality.codec)) &&
      (length?.matches(track.duration) ?? true);

  int _order(int cmp) => descending ? -cmp : cmp;

  int _number(int? a, int? b) {
    if (a == null) return b == null ? 0 : 1;
    if (b == null) return -1;
    return _order(a.compareTo(b));
  }

  int compareTracks(Track a, Track b) {
    final cmp = switch (sort) {
      BrowseSort.quality => _order(
        a.quality.tier.index.compareTo(b.quality.tier.index),
      ),
      BrowseSort.format => _order(_text(a.quality.codec, b.quality.codec)),
      BrowseSort.folder => _order(_text(a.folder, b.folder)),
      BrowseSort.rate => _number(a.sampleRateHz, b.sampleRateHz),
      BrowseSort.plays => _order(a.playCount.compareTo(b.playCount)),
      BrowseSort.year => _number(a.year, b.year),
      BrowseSort.duration => _order(a.duration.compareTo(b.duration)),
      BrowseSort.artist => _order(_text(a.artist, b.artist)),
      BrowseSort.album => _order(_text(a.album, b.album)),
      _ => _order(_title(a, b)),
    };
    if (cmp != 0) return cmp;
    final title = sort == BrowseSort.title ? 0 : _title(a, b);
    return title != 0 ? title : a.id.compareTo(b.id);
  }

  int compareGroups(BrowseGroup a, BrowseGroup b) {
    final cmp = switch (sort) {
      BrowseSort.count => _order(a.tracks.length.compareTo(b.tracks.length)),
      BrowseSort.duration => _order(a.duration.compareTo(b.duration)),
      BrowseSort.year => _number(a.lead.year, b.lead.year),
      BrowseSort.artist => _order(_text(a.lead.artist, b.lead.artist)),
      _ => _order(_text(a.name, b.name)),
    };
    if (cmp != 0) return cmp;
    final name = _text(a.name, b.name);
    return name != 0 ? name : a.lead.id.compareTo(b.lead.id);
  }

  static int _text(String a, String b) =>
      a.toLowerCase().compareTo(b.toLowerCase());
  static int _title(Track a, Track b) {
    // Keep the catalog's pinyin buckets, with unindexed tracks at the end.
    final bucket = (a.indexKey == '#' ? '~' : a.indexKey).compareTo(
      b.indexKey == '#' ? '~' : b.indexKey,
    );
    return bucket != 0 ? bucket : _text(a.title, b.title);
  }
}

class BrowseGroup {
  BrowseGroup(this.name);
  final String name;
  final tracks = <Track>[];
  Track get lead => tracks.first;
  late final duration = tracks.fold(
    Duration.zero,
    (sum, t) => sum + t.duration,
  );
  late final album = Album(title: name, artist: lead.artist, lead: lead);
}

List<BrowseGroup> browseGroups(
  Iterable<Track> tracks,
  int view,
  LibraryBrowse options,
) {
  final groups = <(String, String), BrowseGroup>{};
  for (final t in tracks) {
    final name = switch (view) {
      1 => t.album,
      2 => t.artist,
      5 => t.genre,
      _ => t.folder,
    };
    final key = (name, view == 1 ? t.artist : '');
    (groups[key] ??= BrowseGroup(name)).tracks.add(t);
  }
  return groups.values.toList()..sort(options.compareGroups);
}
