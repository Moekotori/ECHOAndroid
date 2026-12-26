import 'package:echo_platform/echo_platform.dart';

import 'sample_cloud_library.dart';

class SampleNavidrome extends NavidromeLibrary {
  SampleNavidrome(this.cloud);

  final SampleCloudLibrary cloud;
  final _starred = <String>{'2'};
  final _offlinePolicies = <String, NavidromeOfflinePolicy>{};
  final _playlistTitles = {'mix': 'Jazz collection'};
  final _playlistSongs = <String, List<String>>{
    'mix': ['1', '2', '1'],
  };
  static const _titles = {
    '1': 'Blue in Green',
    '2': 'So What',
    '3': 'All Blues',
  };
  static const _album = NavidromeRow(
    key: 'album',
    name: 'Kind of Blue',
    artist: 'Miles Davis',
    year: 1959,
  );
  static const _artist = NavidromeRow(
    key: 'artist',
    name: 'Miles Davis',
    albumCount: 1,
  );

  @override
  Future<void> login({
    required String address,
    required String username,
    required String password,
    required bool save,
    bool apiKey = false,
  }) => cloud.loginWithPassword(
    CloudProvider.navidrome,
    address: address,
    username: username,
    password: password,
    save: save,
  );

  @override
  Future<List<NavidromeRow>> folders(String sourceId) async => const [
    NavidromeRow(key: 'default', name: 'Music'),
  ];

  NavidromeRow _song(String sourceId, String id, int index) => NavidromeRow(
    key: id,
    name: _titles[id]!,
    starred: _starred.contains(id),
    index: index,
    suffix: 'flac',
    year: 1959,
    sampleRate: 44100,
    song: CloudEntry(
      key: id,
      name: _titles[id]!,
      trackId: 'cloud:$sourceId:$id',
      title: _titles[id]!,
      artist: _artist.name,
      album: _album.name,
      duration: const Duration(minutes: 5, seconds: 20),
    ),
  );

  @override
  Future<NavidromePageData> page(
    String sourceId,
    NavidromeView view, {
    String? key,
    String? folder,
    String query = '',
    int offset = 0,
    NavidromeSort sort = NavidromeSort.alphabeticalByName,
    int? queueIndex,
  }) async {
    final rows = switch (view) {
      NavidromeView.albums || NavidromeView.artistAlbums => [_album],
      NavidromeView.artists => [_artist],
      NavidromeView.genres => const [NavidromeRow(key: 'Pop', name: 'Pop')],
      NavidromeView.playlists => [
        for (final entry in _playlistTitles.entries)
          NavidromeRow(
            key: entry.key,
            name: entry.value,
            songCount: _playlistSongs[entry.key]!.length,
          ),
      ],
      NavidromeView.favorites => [
        for (final (index, id) in _starred.indexed) _song(sourceId, id, index),
      ],
      NavidromeView.playlistTracks => [
        for (final (index, id)
            in (_playlistSongs[key] ?? const <String>[]).indexed)
          _song(sourceId, id, index),
      ],
      _ => [
        for (final (index, id) in _titles.keys.indexed)
          _song(sourceId, id, index),
      ],
    };
    final needle = query.toLowerCase();
    return NavidromePageData(
      rows
          .where(
            (row) => [
              row.name,
              row.artist,
              row.song?.artist ?? '',
              row.song?.album ?? '',
            ].any((value) => value.toLowerCase().contains(needle)),
          )
          .skip(offset)
          .toList(),
    );
  }

  @override
  Future<String?> change(
    String sourceId,
    NavidromeChange action, {
    String? key,
    String? name,
    String? song,
    int? index,
    String? kind,
    int? rating,
    int? position,
    String? comment,
    bool? public,
    String? stream,
    String? homepage,
    int? destination,
    String? editRevision,
  }) async {
    switch (action) {
      case NavidromeChange.star:
        _starred.add(song!);
      case NavidromeChange.unstar:
        _starred.remove(song);
      case NavidromeChange.createPlaylist:
        final id = DateTime.now().microsecondsSinceEpoch.toString();
        _playlistTitles[id] = name!;
        _playlistSongs[id] = [?song];
        return id;
      case NavidromeChange.renamePlaylist:
        _playlistTitles[key!] = name!;
      case NavidromeChange.deletePlaylist:
        _playlistTitles.remove(key);
        _playlistSongs.remove(key);
      case NavidromeChange.addSong:
        _playlistSongs[key]!.add(song!);
      case NavidromeChange.removeSong:
        _playlistSongs[key]!.removeAt(index!);
      default:
        break;
    }
    return null;
  }

  @override
  Future<NavidromeAccountData> account(
    String source,
    NavidromeAccountView view, {
    int offset = 0,
  }) async => const NavidromeAccountData([], Duration.zero, 0, null);

  @override
  Future<void> savePlayingQueue(String source, {required String revision}) async {}

  @override
  Future<void> offline(String source, String key, bool download) async {}

  @override
  Future<NavidromeOfflinePolicy> offlinePolicy(
    String source, {
    NavidromeOfflinePolicy? policy,
  }) async {
    if (policy != null) _offlinePolicies[source] = policy;
    return _offlinePolicies[source] ?? (wifiOnly: false, favorites: false);
  }

  @override
  Future<void> settings(
    String sourceId, {
    required int bitRate,
    required bool scrobble,
  }) async {}
}
