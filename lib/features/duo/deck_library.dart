import 'dart:math' as math;

/// How deep the album page is: the cover grid, or one album's songs drilled
/// into from it.
enum DeckLibraryLevel { grid, album }

/// How a page of rows stands. Loading is in flight and never sent again;
/// failed is fetched again when the cursor comes near.
enum DeckLibPageState { loading, ready, failed }

/// The grid lays an album row out as this many cells.
const deckGridColumns = 4;

/// One cell of the album grid. Fields tolerate faults the way the USB
/// diagnostics do: a missing or mistyped field is an empty label, never a
/// thrown page. An album without a name still names nothing rather than
/// hiding between the others.
class DeckAlbumRow {
  DeckAlbumRow.fromMap(Map data)
    : id = data['id'] is String ? data['id'] as String : '',
      title = data['title'] is String ? data['title'] as String : '',
      artist = data['artist'] is String ? data['artist'] as String : '',
      trackCount = data['trackCount'] is int ? data['trackCount'] as int : 0,
      coverId = data['coverId'] is String ? data['coverId'] as String : null;

  final String id;
  final String title, artist;
  final int trackCount;

  /// The track whose artwork stands for the album. Null means the album
  /// has no cover and the grid draws its own.
  final String? coverId;
}

/// One row of an album's song list.
class DeckSongRow {
  DeckSongRow.fromMap(Map data)
    : id = data['id'] is String ? data['id'] as String : '',
      title = data['title'] is String ? data['title'] as String : '',
      artist = data['artist'] is String ? data['artist'] as String : '',
      album = data['album'] is String ? data['album'] as String : null,
      durationMs = data['durationMs'] is int ? data['durationMs'] as int : 0,
      trackNumber = data['trackNumber'] is int
          ? data['trackNumber'] as int
          : null,
      discNumber = data['discNumber'] is int ? data['discNumber'] as int : null;

  final String id;
  final String title, artist;
  final String? album;
  final int durationMs;

  /// Only the album's own list reports these, in album order.
  final int? trackNumber, discNumber;
}

/// One offset-keyed page of rows, or an album's whole song list.
class DeckLibPage<T> {
  DeckLibPage.loading()
    : state = DeckLibPageState.loading,
      total = 0,
      rows = const [];
  DeckLibPage.ready(this.total, this.rows) : state = DeckLibPageState.ready;
  DeckLibPage.failed()
    : state = DeckLibPageState.failed,
      total = 0,
      rows = const [];

  final DeckLibPageState state;
  final int total;
  final List<T> rows;
}

/// The lower screen's album page: how deep, where the cursors are, and the
/// pages of albums already read. Pages are stored by their absolute offset,
/// so a cursor is an index into the catalog, not into a page. The
/// controller owns the channel and the focus; this owns the meaning.
class DeckLibrary {
  /// The engine's page limit for the album grid. The engine clamps anything
  /// else it is sent.
  static const albumPageSize = 60;

  DeckLibraryLevel level = DeckLibraryLevel.grid;
  int gridCursor = 0;
  int albumCursor = 0;

  /// The album drilled into. The grid row carries the name, the artist and
  /// the count: the album tracks answer has none of them.
  DeckAlbumRow? album;

  /// The drilled album's songs, whole. The engine caps an album at 1000.
  DeckLibPage<DeckSongRow>? albumSongs;

  /// Set by the UI once a touch drag moved the rows. The next arrow key
  /// re-anchors the selection to the first whole row in view before it
  /// moves, so the frame is never left outside the viewport.
  bool scrolled = false;

  /// Set by the UI: the first whole row in view, cursor aside.
  int? Function()? reanchor;

  /// Where a touch scroll ended, so pages near the viewport load even
  /// though the cursor never moved. Null whenever the library is reset.
  int? touchIndex;

  final _albums = <int, DeckLibPage<DeckAlbumRow>>{};

  /// Opening, closing and a replaced engine all land here: the cover grid,
  /// the first cell, and no pages. Nothing of the last look is kept, so
  /// reopening starts over instead of half-remembering it.
  void reset() {
    showGrid();
    gridCursor = 0;
    _albums.clear();
  }

  void showGrid() {
    level = DeckLibraryLevel.grid;
    albumCursor = 0;
    album = null;
    albumSongs = null;
    scrolled = false;
    touchIndex = null;
  }

  /// The catalog size. Null until the first page is in.
  int? get albumsTotal =>
      _albums[0]?.state == DeckLibPageState.ready ? _albums[0]!.total : null;

  DeckLibPage<DeckAlbumRow>? albumPage(int offset) => _albums[offset];

  /// The row at an absolute index, or null while its page is missing — a
  /// cursor never lands on a cell it cannot see.
  DeckAlbumRow? albumAt(int index) {
    if (index < 0) return null;
    final page = _albums[(index ~/ albumPageSize) * albumPageSize];
    if (page == null || page.state != DeckLibPageState.ready) return null;
    final at = index % albumPageSize;
    return at < page.rows.length ? page.rows[at] : null;
  }

  DeckSongRow? albumSongAt(int index) {
    final page = albumSongs;
    if (page == null || page.state != DeckLibPageState.ready) return null;
    if (index < 0 || index >= page.rows.length) return null;
    return page.rows[index];
  }

  /// Every read the visible area still needs: the grid pages around the
  /// cursor — or around where a touch scroll ended, one page either way —
  /// and the drilled album's songs. A page still loading is in flight and
  /// never asked again; a failed one is.
  List<(String, Map<String, Object?>)> pending() {
    final reads = <(String, Map<String, Object?>)>[];
    if (level == DeckLibraryLevel.album) {
      final page = albumSongs;
      final album = this.album;
      if (album != null &&
          album.id.isNotEmpty &&
          (page == null || page.state == DeckLibPageState.failed)) {
        reads.add(('libraryAlbumTracks', {'albumId': album.id}));
      }
      return reads;
    }
    // The touch anchor counts too: the viewport may stand far from the
    // cursor after a drag, and its pages should not wait for a key.
    final centerPage = (touchIndex ?? gridCursor) ~/ albumPageSize;
    final total = albumsTotal;
    final last = total == null || total <= 0
        ? null
        : math.max((total - 1) ~/ albumPageSize, 0);
    for (final pageNumber in [centerPage - 1, centerPage, centerPage + 1]) {
      if (pageNumber < 0 || (last != null && pageNumber > last)) continue;
      // Pages are named on the wire by their absolute offset.
      final offset = pageNumber * albumPageSize;
      final page = _albums[offset];
      if (page != null && page.state != DeckLibPageState.failed) continue;
      reads.add(('libraryAlbums', {'offset': offset, 'limit': albumPageSize}));
    }
    return reads;
  }

  /// Accepts an answer. Rows parse leniently: a bad row is a row of empty
  /// labels, never a lost page.
  void accept(String what, Map data) => switch (what) {
    'libraryAlbums' => _acceptAlbums(data),
    _ => _acceptAlbumTracks(data),
  };

  void _acceptAlbums(Map data) {
    _albums[_offsetOf(data)] = DeckLibPage.ready(_totalOf(data), [
      for (final row in _listOf(data))
        if (row is Map) DeckAlbumRow.fromMap(row),
    ]);
  }

  /// The album's own list. The album id it echoes is checked by the caller:
  /// a late answer for an album already left must not land here.
  void _acceptAlbumTracks(Map data) {
    final rows = [
      for (final row in _listOf(data))
        if (row is Map) DeckSongRow.fromMap(row),
    ];
    albumSongs = DeckLibPage.ready(
      data['total'] is int ? data['total'] as int : rows.length,
      rows,
    );
  }

  int _offsetOf(Map data) => data['offset'] is int ? data['offset'] as int : 0;
  int _totalOf(Map data) => data['total'] is int ? data['total'] as int : 0;
  List _listOf(Map data) =>
      data['items'] is List ? data['items'] as List : const [];

  void fail(String what, Map<String, Object?> fields) => switch (what) {
    'libraryAlbums' =>
      _albums[fields['offset'] is int ? fields['offset'] as int : 0] =
          DeckLibPage<DeckAlbumRow>.failed(),
    _ => albumSongs = DeckLibPage<DeckSongRow>.failed(),
  };

  /// A read is going out: the page it names stands loading until the
  /// answer lands or fails, and nothing asks for it again meanwhile.
  void markLoading(String what, Map<String, Object?> fields) => switch (what) {
    'libraryAlbums' =>
      _albums[fields['offset'] is int ? fields['offset'] as int : 0] =
          DeckLibPage<DeckAlbumRow>.loading(),
    _ => albumSongs = DeckLibPage<DeckSongRow>.loading(),
  };

  /// The library changed under us: the pages on show are void, and the
  /// next `pending()` reads them again.
  void refresh() {
    if (level == DeckLibraryLevel.album) {
      albumSongs = null;
    } else {
      _albums.clear();
    }
  }
}
