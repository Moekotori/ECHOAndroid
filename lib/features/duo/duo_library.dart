import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../l10n/localization.dart';
import 'deck_controller.dart';
import 'deck_library.dart';

// The console's palette.
const _mint = Color(0xff81ecd0);
const _muted = Color(0xffa5b3c5);
const _dark = Color(0xff0c141f);
const _tile = Color(0xff162331);
const _tileSelected = Color(0xff1c3039);
const _rowHeight = 52.0;

/// A grid cell: a square cover with two small lines under it.
const _cellExtent = 190.0;

/// The gap between the cells; the row stride is the cell plus the gap.
const _gridSpacing = 10.0;

/// How far the grid advances with every row of cells.
const _gridStride = _cellExtent + _gridSpacing;

String _time(int ms) {
  final seconds = ms.clamp(0, 1 << 48) ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// The library that covers the queue while it is open. It scrolls by
/// itself; the transport bar and the hint bar stay visible below it. The
/// console owns the tabs in the top bar, which open and close this.
class DuoLibrary extends StatefulWidget {
  const DuoLibrary({super.key, required this.deck});

  final DeckController deck;

  @override
  State<DuoLibrary> createState() => _DuoLibraryState();
}

class _DuoLibraryState extends State<DuoLibrary> {
  // One scroll position serves the grid and both lists: only one of them
  // exists at a time, so the controller always has the one client it needs.
  final _scroll = ScrollController();

  /// The last cursor the reveal handled. The rows scroll back to the
  /// selection only when it moved — never because an unrelated message
  /// rebuilt the layer while a touch scroll stands far from it.
  int _fingerprint = -1;

  /// One artwork loader per cover, kept for good: `CoverImage` caches by
  /// the callback's identity, so a fresh closure every build would cache
  /// nothing at all.
  final _loaders = <String, Future<Uint8List?> Function(int)>{};

  DeckController get deck => widget.deck;

  @override
  void initState() {
    super.initState();
    deck.library.reanchor = _firstWholeIndex;
  }

  @override
  void dispose() {
    if (identical(deck.library.reanchor, _firstWholeIndex)) {
      deck.library.reanchor = null;
    }
    _scroll.dispose();
    super.dispose();
  }

  /// The first row wholly inside the viewport, as an absolute index — the
  /// place a re-anchoring arrow key puts the selection before it moves.
  int? _firstWholeIndex() {
    if (!mounted || !_scroll.hasClients) return null;
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.viewportDimension <= 0) {
      return null;
    }
    final total = _total;
    if (total == null || total <= 0) return null;
    final perRow = _rowsPerPage;
    final extent = perRow == 1 ? _rowHeight : _gridStride;
    final row = (position.pixels / extent).ceil().clamp(
      0,
      (total - 1) ~/ perRow,
    );
    return row * perRow;
  }

  int get _rowsPerPage =>
      deck.library.level == DeckLibraryLevel.album ? 1 : deckGridColumns;

  /// How far the list on show goes, or null while its first page is out.
  int? get _total {
    final library = deck.library;
    return library.level == DeckLibraryLevel.album
        ? library.albumSongs?.state == DeckLibPageState.ready
              ? library.albumSongs!.rows.length
              : null
        : library.albumsTotal;
  }

  int get _cursor => deck.library.level == DeckLibraryLevel.album
      ? deck.library.albumCursor
      : deck.library.gridCursor;

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      // A touch drag moved the rows out from under the selection. It stays
      // where it is, visibly off-screen or not, until the next arrow key.
      deck.library.scrolled = true;
    } else if (notification is ScrollEndNotification) {
      final first = _firstWholeIndex();
      if (first != null) deck.fillAround(first);
    }
    return false;
  }

  /// Brings a moved selection back into view, whole.
  void _reveal() {
    if (!mounted || !_scroll.hasClients) return;
    final fingerprint = Object.hash(deck.library.level, _cursor);
    if (fingerprint == _fingerprint) return;
    _fingerprint = fingerprint;
    final position = _scroll.position;
    if (!position.hasContentDimensions || position.viewportDimension <= 0) {
      return;
    }
    final perRow = _rowsPerPage;
    final extent = perRow == 1 ? _rowHeight : _gridStride;
    final top = (_cursor ~/ perRow) * extent;
    final height = position.viewportDimension;
    if (top < position.pixels || top + extent > position.pixels + height) {
      final target = (top - (height - extent) / 2).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    }
  }

  Future<Uint8List?> Function(int) _loader(String coverId) =>
      _loaders.putIfAbsent(
        coverId,
        () => (size) => deck.loadArtwork(coverId, size),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    return ColoredBox(
      key: const ValueKey('duo-library'),
      color: _dark,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: deck.library.level == DeckLibraryLevel.album
            ? _albumSongs(l10n)
            : _albums(l10n),
      ),
    );
  }

  // ─── The three views ────────────────────────────────────────────────

  Widget _albums(AppLocalizations l10n) {
    final library = deck.library;
    final first = library.albumPage(0);
    if (first == null || first.state != DeckLibPageState.ready) {
      return _center(
        l10n,
        failed: first?.state == DeckLibPageState.failed,
      );
    }
    if (first.total == 0) return _empty(l10n);
    return GridView.builder(
      key: const ValueKey('duo-lib-grid'),
      controller: _scroll,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: deckGridColumns,
        crossAxisSpacing: 8,
        mainAxisSpacing: _gridSpacing,
        mainAxisExtent: _cellExtent,
      ),
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      itemCount: first.total,
      itemBuilder: (context, index) =>
          _albumCell(l10n, index, library.albumAt(index)),
    );
  }

  Widget _albumSongs(AppLocalizations l10n) {
    final library = deck.library;
    final album = library.album!;
    final page = library.albumSongs;
    final failed = page?.state == DeckLibPageState.failed;
    return Column(
      children: [
        Padding(
          key: const ValueKey('duo-lib-album-head'),
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              '${album.title} · ${album.artist} · '
              '${l10n.trackCount(album.trackCount)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: _muted,
              ),
            ),
          ),
        ),
        Expanded(
          child: page == null || failed
              ? _center(l10n, failed: failed)
              : page.rows.isEmpty
              ? _empty(l10n)
              : ListView.builder(
                  key: const ValueKey('duo-lib-album-list'),
                  controller: _scroll,
                  itemExtent: _rowHeight,
                  padding: EdgeInsets.zero,
                  itemCount: page.rows.length,
                  itemBuilder: (context, index) => _songRow(
                    l10n,
                    index: index,
                    keyPrefix: 'duo-lib-album-song',
                    row: page.rows[index],
                    number: page.rows[index].trackNumber ?? index + 1,
                    subtitle: page.rows[index].artist,
                    selected:
                        library.albumCursor == index &&
                        deck.focus == DeckFocus.library,
                    failed: false,
                    onTap: () => deck.playAlbumSongAt(index),
                  ),
                ),
        ),
      ],
    );
  }

  // ─── Rows and cells ─────────────────────────────────────────────────

  Widget _albumCell(AppLocalizations l10n, int index, DeckAlbumRow? row) {
    final library = deck.library;
    final selected =
        library.gridCursor == index && deck.focus == DeckFocus.library;
    if (row == null) {
      final failed = library
          .albumPage((index ~/ DeckLibrary.albumPageSize) *
              DeckLibrary.albumPageSize)
          ?.state ==
      DeckLibPageState.failed;
      return SizedBox(
        key: ValueKey('duo-lib-album-$index'),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: failed ? Colors.transparent : _tile,
            borderRadius: BorderRadius.circular(12),
          ),
          child: failed ? _failedWord(l10n) : null,
        ),
      );
    }
    return Semantics(
      key: ValueKey('duo-lib-album-$index'),
      button: true,
      selected: selected,
      child: Material(
        color: selected ? _tileSelected : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? _mint : Colors.transparent,
            width: 2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => deck.openAlbumAt(index),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CoverImage(
                  CoverArt(
                    row.id.hashCode & 0x7fffffff,
                    loadBytes: row.coverId == null
                        ? null
                        : _loader(row.coverId!),
                  ),
                  radius: 10,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title.isEmpty ? l10n.unknownTrack : row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      row.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: _muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One row of a song list, laid out like a queue row. While its page is
  /// out it is a quiet block; where the page failed, a word.
  Widget _songRow(
    AppLocalizations l10n, {
    required int index,
    required String keyPrefix,
    required DeckSongRow? row,
    required bool selected,
    required int number,
    String? subtitle,
    required bool failed,
    VoidCallback? onTap,
  }) {
    if (row == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: SizedBox(
          key: ValueKey('$keyPrefix-$index'),
          height: _rowHeight - 4,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: failed ? Colors.transparent : _tile,
              borderRadius: BorderRadius.circular(10),
            ),
            child: failed ? Center(child: _failedWord(l10n)) : null,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Semantics(
        key: ValueKey('$keyPrefix-$index'),
        button: true,
        selected: selected,
        child: Material(
          color: selected ? _tileSelected : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? _mint : Colors.transparent,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  child: Center(
                    child: Text(
                      '$number',
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  ),
                ),
                Expanded(
                  flex: 5,
                  child: Text(
                    row.title.isEmpty ? l10n.unknownTrack : row.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Text(
                    subtitle ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 14),
                  ),
                ),
                SizedBox(
                  width: 74,
                  child: Text(
                    row.durationMs > 0 ? _time(row.durationMs) : '—',
                    textAlign: TextAlign.end,
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Between the rows ───────────────────────────────────────────────

  /// No rows yet: a spinner, or a word where the first page failed.
  Widget _center(AppLocalizations l10n, {required bool failed}) {
    if (failed) return Center(child: _failedWord(l10n));
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: _mint),
          const SizedBox(height: 12),
          Text(l10n.loading, style: const TextStyle(color: _muted)),
        ],
      ),
    );
  }

  Widget _empty(AppLocalizations l10n) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.library_music_outlined, size: 46, color: _muted),
        const SizedBox(height: 16),
        Text(
          l10n.duoLibraryEmpty,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );

  Widget _failedWord(AppLocalizations l10n) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.error_outline_rounded, size: 15, color: _muted),
      const SizedBox(width: 6),
      Text(
        l10n.duoLibraryFailed,
        style: const TextStyle(fontSize: 12.5, color: _muted),
      ),
    ],
  );
}
