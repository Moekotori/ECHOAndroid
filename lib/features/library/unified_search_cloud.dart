part of 'unified_search_page.dart';

extension _CloudSearch on _SearchState {
  Future<void> _loadCloudSources() async {
    final cloud = CloudLibrary.device;
    final index = CloudIndexLibrary.device;
    if (cloud == null || index == null) return;
    try {
      final saved = (await cloud.sources()).entries;
      final available = await Future.wait(
        saved.map((source) async {
          if (source.provider == CloudProvider.navidrome) return source;
          try {
            return (await index.status(source.id)).indexed ? source : null;
          } on Exception {
            return null;
          }
        }),
      );
      if (!mounted) return;
      _updateCloudSources(available.whereType<CloudSource>().toList());
    } on Exception {
      // Cloud discovery is independent of local and Echo Link search.
    }
  }

  String _cloudLabel(CloudSource source) =>
      source.name.isEmpty ? source.provider.label : source.name;

  Map<_Category, NavidromeView> _cloudCategories(CloudSource source) => {
    _Category.tracks: NavidromeView.tracks,
    if (source.provider == CloudProvider.navidrome) ...{
      _Category.albums: NavidromeView.albums,
      _Category.artists: NavidromeView.artists,
      _Category.playlists: NavidromeView.playlists,
    },
  };

  Iterable<_SearchGroup> _cloudGroups(Object scope, String query) sync* {
    final l = context.l10n;
    final titles = {
      _Category.tracks: l.tracks,
      _Category.albums: l.albums,
      _Category.artists: l.libraryArtists,
      _Category.playlists: l.playlists,
    };
    for (final source in _cloudSources) {
      if (scope != _Scope.all && scope != source) continue;
      for (final entry in _cloudCategories(source).entries) {
        if (_category != _Category.all && _category != entry.key) continue;
        final view = entry.value;
        var offline = false;
        yield (
          title: '${_cloudLabel(source)} · ${titles[entry.key]}',
          section: _section((source, view), (cursor, _) async {
            if (source.provider != CloudProvider.navidrome) {
              return _indexedCloudWindow(source, query, cursor);
            }
            try {
              return await _navidromeWindow(
                source,
                view,
                query,
                cursor,
                offline: offline,
              );
            } on PlatformException catch (error) {
              if (cursor != 0 ||
                  view != NavidromeView.tracks ||
                  !{
                    'network',
                    'cloudUnavailable',
                    'serverError',
                  }.contains(error.code)) {
                rethrow;
              }
              final result = await _navidromeWindow(
                source,
                view,
                query,
                0,
                offline: true,
              );
              if (result.rows.isEmpty) rethrow;
              offline = true;
              return result;
            }
          }),
        );
      }
    }
  }

  Future<_SearchWindow> _indexedCloudWindow(
    CloudSource source,
    String query,
    int cursor,
  ) async {
    final page = await const CloudIndexLibrary().search(
      source.id,
      query,
      cursor.toString(),
    );
    return (
      rows: [
        for (final entry in page.entries)
          if (!entry.isFolder)
            _cloudSong(source, entry, cloudTrack(source, entry)),
      ],
      next: int.tryParse(page.nextCursor ?? ''),
    );
  }

  Future<_SearchWindow> _navidromeWindow(
    CloudSource source,
    NavidromeView view,
    String query,
    int cursor, {
    required bool offline,
  }) async {
    const library = NavidromeLibrary();
    final page = await library.page(
      source.id,
      offline ? NavidromeView.offline : view,
      query: query,
      offset: cursor,
    );
    return (
      rows: [
        for (final row in page.entries)
          if (row.song case final song?)
            _cloudSong(
              source,
              song,
              navidromeTrack(source.id, row),
              offline: offline,
            )
          else if (!offline && view != NavidromeView.tracks)
            _SearchRow(
              row.key,
              row.name,
              subtitle: row.artist,
              cover: remoteCover(source.id, row),
              icon: switch (view) {
                NavidromeView.artists => Icons.person_outline,
                NavidromeView.playlists => Icons.queue_music_rounded,
                _ => Icons.album_outlined,
              },
              onTap: (context) => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => NavidromePage(
                    library: library,
                    source: source,
                    parent: row,
                    detail: switch (view) {
                      NavidromeView.artists => NavidromeView.artistAlbums,
                      NavidromeView.playlists => NavidromeView.playlistTracks,
                      _ => NavidromeView.albumTracks,
                    },
                  ),
                ),
              ),
            ),
      ],
      next: page.nextOffset,
    );
  }

  _SearchRow _cloudSong(
    CloudSource source,
    CloudEntry entry,
    Track track, {
    bool offline = false,
  }) => _SearchRow(
    track.id,
    track.title,
    subtitle: _detail([
      track.artist,
      track.album,
      if (offline && mounted) context.l10n.parityOffline,
    ]),
    cover: track.cover,
    icon: Icons.music_note_rounded,
    track: track,
    cloud: entry,
    onTap: (context) {
      final window = _sections[(source, NavidromeView.tracks)]?.queueAt(track);
      if (window == null) return;
      _remote?.setRemoteMode(false);
      final indexed = source.provider != CloudProvider.navidrome;
      PlayerScope.read(context).playCloudEntries(
        source.id,
        [for (final row in window.rows) (row.track!, row.cloud!)],
        window.index,
        entireQueue: true,
        continuation: window.next == null
            ? null
            : {
                'view': indexed
                    ? 'index'
                    : offline
                    ? 'offline'
                    : 'tracks',
                'query': _query,
                'cursor': indexed ? window.next.toString() : window.next,
              },
      );
    },
  );
}
