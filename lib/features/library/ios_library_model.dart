import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../bands/band_directory.dart';
import '../bands/band_library.dart';
import 'track.dart';

/// One listener per native EventChannel. Home, Files, search and onboarding
/// always read the same snapshot, including while a tab is offstage.
class IosLibraryModel extends ChangeNotifier {
  IosLibraryModel(this.files) {
    _subscription = files.states.listen(
      _receive,
      onError: (Object _) {
        failed = true;
        notifyListeners();
      },
    );
  }

  final IosAudioFiles files;
  late final StreamSubscription<Map<Object?, Object?>> _subscription;
  IosTrackIndex index = IosTrackIndex(const [], const []);
  List<Map> playlists = const [];
  List<Track> recent = const [];
  bool loaded = false;
  bool failed = false;
  bool importing = false;
  bool _disposed = false;

  void _receive(Map<Object?, Object?> data) {
    final rows = data['tracks'] as List? ?? const [];
    final favorites = data['favorites'] as List? ?? const [];
    if (!identical(rows, index.rows) ||
        !identical(favorites, index.favoriteIds)) {
      index = IosTrackIndex(rows, favorites);
    }
    playlists = (data['playlists'] as List? ?? const []).cast<Map>();
    recent = index.resolve(data['recent']);
    loaded = true;
    failed = false;
    notifyListeners();
  }

  Future<int?> importAudio({bool folder = false}) async {
    if (importing) return null;
    importing = true;
    notifyListeners();
    try {
      return await (folder ? files.importFolder() : files.importFiles());
    } finally {
      importing = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

class IosLibraryScope extends InheritedNotifier<IosLibraryModel> {
  const IosLibraryScope({
    super.key,
    required super.notifier,
    required super.child,
  });

  static IosLibraryModel? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<IosLibraryScope>()?.notifier;
}

/// Derived rows are reused while native updates only recent activity or playlists.
class IosTrackIndex {
  IosTrackIndex(this.rows, this.favoriteIds) {
    final liked = favoriteIds.cast<String>().toSet();
    for (final row in rows.cast<Map>()) {
      final track = _track(row, liked);
      tracks.add(track);
      byId[track.id] = track;
      if (row['available'] == false) unavailable.add(track.id);
      if (row['isCue'] == true) cueTracks.add(track.id);
      if (row['hasSelectedLyrics'] == true) withSelectedLyrics.add(track.id);
      if (row['albumArtist'] case final String artist when artist.isNotEmpty) {
        _albumArtists[track.id] = artist;
      }
    }
  }

  final List rows;
  final List favoriteIds;
  final tracks = <Track>[];
  final byId = <String, Track>{};
  final unavailable = <String>{};
  final withSelectedLyrics = <String>{};
  final cueTracks = <String>{};
  final _albumArtists = <String, String>{};
  late final favorites = tracks.where((track) => track.favorite).toList();
  late final playable = available(tracks);
  late final added = playable.reversed.toList(growable: false);
  late final genres = _group((track) => track.genre);
  late final genreKeys = genres.keys.toList();

  List<Track> available(List<Track> source) => unavailable.isEmpty
      ? source
      : source
            .where((t) => !unavailable.contains(t.id))
            .toList(growable: false);

  late final _searchText = [
    for (final track in playable)
      [
        track.title,
        track.artist,
        track.album,
        track.albumArtist,
        track.genre,
        track.fileName,
        track.composer,
      ].whereType<String>().join(' ').toLowerCase(),
  ];

  List<Track> search(List<String> terms) => [
    for (var i = 0; i < playable.length; i++)
      if (terms.every(_searchText[i].contains)) playable[i],
  ];

  late final albums = _group(
    (track) =>
        '${albumArtist(track).toLowerCase()}\u0000${track.album.toLowerCase()}',
  );
  late final artists = _group((track) => track.artist);
  late final albumKeys = albums.keys.toList();
  late final artistKeys = artists.keys.toList();
  List<String>? _bandNames;
  List<Track> _bandTracks = const [];
  List<Track> bandTracks(List<String> names) {
    if (identical(_bandNames, names)) return _bandTracks;
    _bandNames = names;
    final keys = names.map(bandCreditKey).toSet();
    return _bandTracks = [
      for (final t in tracks)
        if (BandLibrary.trackCredits(
          t,
        ).any((name) => keys.contains(bandCreditKey(name))))
          t,
    ];
  }

  String albumArtist(Track track) => _albumArtists[track.id] ?? track.artist;

  Map<String, List<Track>> _group(String Function(Track) keyFor) {
    final result = <String, List<Track>>{};
    for (final track in tracks) {
      (result[keyFor(track)] ??= []).add(track);
    }
    return result;
  }

  List<Track> resolve(Object? ids) => [
    for (final id in ids as List? ?? const []) ?byId[id],
  ];

  static Track _track(Map row, Set<String> favorites) {
    final id = row['id'] as String;
    final codec = (row['codec'] as String? ?? '').toUpperCase();
    final rate = row['sampleRateHz'] as int?;
    final bits = row['bitsPerChannel'] as int?;
    final lossless = const {'ALAC', 'FLAC', 'PCM'}.contains(codec);
    final quality = !lossless
        ? AudioQuality.lossy(codec, '')
        : bits != null && rate != null && (bits > 16 || rate > 48000)
        ? AudioQuality.hiRes(
            '$bits/${rate % 1000 == 0 ? rate ~/ 1000 : rate / 1000}',
            codec: codec,
          )
        : AudioQuality.lossless(codec);
    return Track(
      id: id,
      title: row['title'] as String,
      artist: row['artist'] as String? ?? '',
      album: row['album'] as String? ?? '',
      duration: Duration(milliseconds: row['durationMs'] as int? ?? 0),
      quality: quality,
      fileName: (row['originalName'] ?? row['fileName']) as String?,
      sizeBytes: row['sizeBytes'] as int?,
      sampleRateHz: rate,
      channelCount: row['channelCount'] as int?,
      composer: row['composer'] as String?,
      trackNumber: row['trackNumber'] as int?,
      discNumber: row['discNumber'] as int?,
      year: row['year'] as int?,
      cover: CoverArt(
        id.hashCode % 360,
        localTrackId: row['hasArtwork'] == true ? id : null,
      ),
      indexKey: '#',
      albumArtist: row['albumArtist'] as String?,
      genre: row['genre'] as String? ?? '',
      favorite: favorites.contains(id),
    );
  }
}
