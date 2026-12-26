part of 'unified_search_page.dart';

const _collectionPageSize = 50;

extension _SearchSources on _SearchState {
  List<_SearchGroup> _groups(Object scope, InstalledPlugin? plugin) {
    if (plugin != null) {
      final controller = _plugins!;
      final term = _query;
      return [
        (
          title: plugin.name,
          section: _section((
            plugin.id,
            plugin.version,
          ), (cursor, _) => _pluginWindow(controller, plugin.id, term, cursor)),
        ),
      ];
    }

    final l = context.l10n;
    final term = _query;
    final library = widget.library;
    final pc = _session;
    final localAbort = _localAbort.future;
    final pcAbort = _pcAbort.future;
    bool includes(_Category category) =>
        _category == _Category.all || _category == category;
    final groups = <_SearchGroup>[];
    void add(Object key, String source, String title, _LoadWindow load) {
      groups.add((title: '$source · $title', section: _section(key, load)));
    }

    if (scope == _Scope.all || scope == _Scope.local) {
      if (_category == _Category.lyrics && library.supportsLyricSearch) {
        add(_Category.lyrics, l.local, l.lyrics, (offset, limit) async {
          final page = await library.searchLyrics(
            term,
            offset: offset,
            limit: limit,
            abort: localAbort,
          );
          if (page.indexing) unawaited(_finishLyricSearch(localAbort));
          return (
            next: page.next,
            rows: page.rows.map((hit) {
              final track = displayDeviceTrack(hit.track);
              return _SearchRow(
                track.id,
                hit.line,
                subtitle: _detail([
                  track.title,
                  track.artist,
                  if (hit.position case final at?)
                    at.toString().split('.').first,
                ]),
                cover: track.cover,
                icon: Icons.lyrics_outlined,
                track: track,
                onTap: (context) => _playLocalHit(
                  context,
                  track,
                  _Category.lyrics,
                  hit.position ?? Duration.zero,
                ),
              );
            }).toList(),
          );
        });
      }
      if (includes(_Category.tracks)) {
        add(_Category.tracks, l.local, l.tracks, (offset, limit) async {
          final page = await library.searchTracks(
            term,
            offset: offset,
            limit: limit,
            abort: localAbort,
          );
          return (
            next: page.next,
            rows: page.rows.map((row) {
              final track = displayDeviceTrack(row);
              return _SearchRow(
                row.id,
                row.title,
                subtitle: _detail([row.artist, row.album ?? '']),
                cover: track.cover,
                icon: Icons.music_note_outlined,
                track: track,
                onTap: (context) => _playLocalHit(
                  context,
                  track,
                  _Category.tracks,
                  Duration.zero,
                ),
              );
            }).toList(),
          );
        });
      }
      if (includes(_Category.albums)) {
        final albumCatalog = _albumCatalog;
        add(_Category.albums, l.local, l.albums, (offset, limit) async {
          final page = await library.searchAlbums(
            term,
            offset: offset,
            limit: limit,
            abort: localAbort,
          );
          return (
            next: page.next,
            rows: [
              for (final row in page.rows)
                if (displayDeviceAlbum(row) case final album?)
                  _SearchRow(
                    row.id,
                    album.title,
                    subtitle: album.artist,
                    cover: album.lead.cover,
                    icon: Icons.album_outlined,
                    onTap: (context) => openAlbum(
                      context,
                      catalog: albumCatalog,
                      source: DeviceAlbumCatalog.source,
                      album: album,
                    ),
                  ),
            ],
          );
        });
      }
      for (final (category, title, kind, parent, icon) in [
        (
          _Category.artists,
          l.libraryArtists,
          LocalCollectionKind.artists,
          LocalCollectionParent.artist,
          Icons.person_outline,
        ),
        (
          _Category.playlists,
          l.playlists,
          LocalCollectionKind.playlists,
          LocalCollectionParent.playlist,
          Icons.queue_music,
        ),
      ]) {
        if (!includes(category)) continue;
        add(
          category,
          l.local,
          title,
          (cursor, _) =>
              _collectionWindow(library, term, kind, parent, icon, cursor),
        );
      }
      if (includes(_Category.moments)) {
        add(
          _Category.moments,
          l.local,
          l.libraryMoments,
          (offset, limit) => _momentWindow(term, offset, limit),
        );
      }
    }

    if (pc != null && (scope == _Scope.all || scope == _Scope.computer)) {
      for (final (category, title, kind, parent) in [
        (_Category.tracks, l.tracks, LinkCatalogKind.songs, null),
        (
          _Category.albums,
          l.albums,
          LinkCatalogKind.albums,
          LinkCatalogParent.album,
        ),
        (
          _Category.artists,
          l.libraryArtists,
          LinkCatalogKind.artists,
          LinkCatalogParent.artist,
        ),
        (
          _Category.playlists,
          l.playlists,
          LinkCatalogKind.playlists,
          LinkCatalogParent.playlist,
        ),
      ]) {
        if (!includes(category)) continue;
        add(
          (pc, kind),
          pc.currentDevice?.name ?? l.computer,
          title,
          (cursor, _) => _pcWindow(pc, pcAbort, term, kind, parent, cursor),
        );
      }
    }
    if (scope == _Scope.all || scope is CloudSource) {
      groups.addAll(_cloudGroups(scope, term));
    }
    return groups;
  }

  void _playLocalHit(
    BuildContext context,
    Track track,
    _Category category,
    Duration from,
  ) {
    final window = _sections[category]?.queueAt(track);
    if (window == null) return;
    PlayerScope.read(context).play(
      track,
      queue: [for (final row in window.rows) row.track!],
      startIndex: window.index,
      from: from,
      continuation: window.next == null
          ? null
          : {'search': category.name, 'query': _query, 'cursor': window.next},
    );
  }

  Future<_SearchWindow> _collectionWindow(
    LocalMusicLibrary library,
    String term,
    LocalCollectionKind kind,
    LocalCollectionParent parent,
    IconData icon,
    int cursor,
  ) async {
    final l = context.l10n;
    final page = await const LocalCollections().page(
      kind,
      page: cursor + 1,
      query: term,
    );
    return (
      next:
          page.entries.isNotEmpty &&
              (cursor + 1) * _collectionPageSize < page.total
          ? cursor + 1
          : null,
      rows: [
        for (final entry in page.entries)
          _SearchRow(
            entry.id,
            entry.title,
            subtitle: l.trackCount(entry.count),
            cover: entry.coverId == null
                ? null
                : CoverArt(entry.id.hashCode, localTrackId: entry.coverId),
            icon: icon,
            onTap: (context) => parent == LocalCollectionParent.artist
                ? openDeviceArtist(context, library: library, entry: entry)
                : Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        body: DeviceLibraryPage(
                          library: library,
                          parent: parent,
                          entry: entry,
                        ),
                      ),
                    ),
                  ),
          ),
      ],
    );
  }

  Future<_SearchWindow> _momentWindow(
    String term,
    int offset,
    int limit,
  ) async {
    final rows = await const LocalLibraryTools().moments(
      term,
      offset: offset,
      limit: limit + 1,
    );
    String stamp(int ms) =>
        Duration(milliseconds: ms).toString().split('.').first;
    return (
      next: rows.length > limit ? offset + limit : null,
      rows: [
        for (final row in rows.take(limit))
          _SearchRow(
            row['id'] as String,
            row['title'] as String,
            subtitle: _detail([
              row['track'] as String,
              row['artist'] as String,
              if (row['endMs'] case final int end)
                '${stamp(row['position'] as int)} – ${stamp(end)}'
              else
                stamp(row['position'] as int),
            ]),
            icon: row['endMs'] == null
                ? Icons.bookmark_outline
                : Icons.repeat_rounded,
            onTap: (context) async {
              try {
                final playback = LocalPlayback.device;
                if (playback == null) return;
                await PlayerScope.read(context).startLocal(
                  () => playback.playMoment(term, row['id'] as String),
                );
              } on Exception {
                if (context.mounted) {
                  showEchoToast(context, context.l10n.libraryActionFailed);
                }
              }
            },
          ),
      ],
    );
  }

  Future<_SearchWindow> _pcWindow(
    CompanionSession pc,
    Future<void> abort,
    String term,
    LinkCatalogKind kind,
    LinkCatalogParent? parent,
    int cursor,
  ) async {
    final page = await pc.catalog.browse(
      kind: kind,
      page: cursor + 1,
      query: term,
      abort: abort,
    );
    return (
      next: page.hasNext && page.page == cursor + 1 && page.entries.isNotEmpty
          ? cursor + 1
          : null,
      rows: [
        for (final row in page.entries)
          _SearchRow(
            row.id,
            row.title,
            subtitle: row.subtitle,
            cover: row.coverId == null ? null : pcTrackCover(pc, row),
            icon: switch (kind) {
              LinkCatalogKind.albums => Icons.album_outlined,
              LinkCatalogKind.artists => Icons.person_outline,
              LinkCatalogKind.playlists => Icons.queue_music,
              _ => Icons.music_note_outlined,
            },
            onTap: parent != null || row.canPlay
                ? (context) => _openPcRow(context, pc, row, parent, page)
                : null,
          ),
      ],
    );
  }

  void _openPcRow(
    BuildContext context,
    CompanionSession pc,
    LinkCatalogEntry row,
    LinkCatalogParent? parent,
    LinkCatalogPage page,
  ) {
    final remote = _remote;
    final device = pc.currentDevice;
    if (remote == null || !identical(remote.companion, pc) || device == null) {
      return;
    }
    if (parent == null) {
      unawaited(_playPc(context, remote, pc, device, row, page));
      return;
    }
    final player = PlayerScope.read(context);
    final library = widget.library;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PcCatalogPage(
          session: pc,
          remote: remote,
          phone: player,
          library: library,
          parent: row,
          parentKind: parent,
        ),
      ),
    );
  }

  Future<void> _playPc(
    BuildContext context,
    RemoteController remote,
    CompanionSession pc,
    LinkDevice device,
    LinkCatalogEntry row,
    LinkCatalogPage page,
  ) async {
    final ticket = _playRequest;
    bool current() =>
        mounted && identical(remote.companion, pc) && ticket == _playRequest;
    try {
      final onPc = device.canControlPlayback && remote.remoteMode;
      await PcCatalogPlayback(kind: LinkCatalogKind.songs, query: _query).play(
        session: pc,
        page: page,
        track: row,
        current: current,
        phone: onPc ? null : PlayerScope.read(context),
        abort: _pcAbort.future,
      );
      if (current() && onPc) remote.refresh();
    } on Exception {
      if (current() && context.mounted) {
        showEchoToast(context, context.l10n.linkFailure);
      }
    }
  }

  Future<_SearchWindow> _pluginWindow(
    PluginController controller,
    String id,
    String term,
    int cursor,
  ) async {
    final page = await controller.searchSource(id, term, cursor + 1);
    return (
      next: page.hasMore ? cursor + 1 : null,
      rows: [
        for (final track in page.tracks)
          _SearchRow(
            ('track', track.id),
            track.title,
            subtitle: _detail([track.artist, track.album]),
            icon: Icons.music_note_outlined,
            onTap: (context) => unawaited(
              _playPlugin(context, controller, id, track, page, cursor + 2),
            ),
          ),
        for (final collection in page.collections)
          _SearchRow(
            (collection.kind, collection.id),
            collection.title,
            subtitle: collection.subtitle,
            icon: switch (collection.kind) {
              'album' => Icons.album_outlined,
              'artist' => Icons.person_outline,
              'playlist' => Icons.queue_music,
              _ => Icons.folder_outlined,
            },
            onTap: (context) => openPluginSources(
              context,
              pluginId: id,
              collection: collection,
            ),
          ),
      ],
    );
  }

  Future<void> _playPlugin(
    BuildContext context,
    PluginController controller,
    String id,
    PluginSourceTrack track,
    PluginSourcePage page,
    int next,
  ) async {
    if (_pluginPlaying) return;
    _pluginPlaying = true;
    try {
      await controller.playSource(
        id,
        track,
        page: page,
        next: next,
        query: _query,
      );
    } on Object {
      if (context.mounted) {
        showEchoToast(context, context.l10n.pluginSourcePlayFailed);
      }
    } finally {
      _pluginPlaying = false;
    }
  }
}

String _detail(List<String> parts) =>
    parts.where((part) => part.isNotEmpty).join(' · ');
