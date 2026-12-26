import 'dart:async';
import 'dart:math' as math;

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/page_activity.dart';
import '../../design/page_loader.dart';
import '../../design/text_switch.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../artist_info/artist_info_client.dart';
import '../library/track.dart';
import 'artist_bands.dart';
import 'band_directory.dart';
import 'band_labels.dart';
import 'band_library.dart';
import 'band_matches.dart';
import 'band_poster.dart';
import 'band_profile.dart';
import 'band_sheet.dart';

/// Fits in the host library's existing slivers, keyboard handling and search.
class BandBrowser extends StatefulWidget {
  const BandBrowser({
    super.key,
    required this.query,
    required this.onClear,
    required this.onOpen,
    required this.controller,
    this.tracks,
    this.session,
    this.revision = 0,
    this.onArtist,
    this.scope,
    this.initialDirectory = false,
  });
  final String query;
  final VoidCallback onClear;
  final ValueChanged<BandRow> onOpen;
  final ScrollController controller;
  final BandArtistOpener? onArtist;
  final List<Track>? tracks;
  final CompanionSession? session;
  final int revision;
  final String? scope;
  final bool initialDirectory;

  @override
  State<BandBrowser> createState() => _BandBrowserState();
}

typedef _Tile = ({BandRow row, String? matched});

class _BandBrowserState extends State<BandBrowser> with PageActivity {
  late bool _local = !widget.initialDirectory;
  String _category = '';
  BandDirectory? _directory;
  BandLibrary? _library;
  BandMatches? _matches;
  bool _loading = true, _failed = false, _paused = false;
  bool _localFailed = false;
  int _loadId = 0, _request = 0, _scan = 0;
  int? _next;
  Completer<void>? _abort;
  List<_Tile> _items = const [];
  int _total = 0;

  @override
  void didUpdateWidget(BandBrowser old) {
    super.didUpdateWidget(old);
    if (old.tracks != widget.tracks ||
        old.session != widget.session ||
        old.revision != widget.revision) {
      _start();
    } else if (old.query != widget.query) {
      _reset();
    }
  }

  @override
  void onPageActivityChanged(bool active) {
    if (active) {
      if (_directory == null ||
          _loading ||
          _library == null && widget.session == null) {
        _start();
      } else {
        _recognize();
      }
    } else {
      _scan++;
      if (_loading) {
        _loadId++;
        _cancel();
      }
    }
  }

  void _cancel() {
    _request++;
    _abort?.complete();
    _abort = null;
  }

  @override
  void dispose() {
    _loadId++;
    _scan++;
    _cancel();
    _matches?.removeListener(_matchesChanged);
    super.dispose();
  }

  Future<void> _matchesChanged() async {
    final addition = _matches?.addition;
    final library = _library;
    if (addition == null ||
        !pageActive ||
        library == null ||
        _loading ||
        _localFailed) {
      return _start();
    }
    final id = _loadId;
    bool current() => mounted && id == _loadId;
    try {
      await library.read(current, addition: addition);
      if (current()) _filter();
    } on Exception {
      if (current()) setState(() => _paused = true);
    }
  }

  Future<void> _start() async {
    final id = ++_loadId;
    _scan++;
    _cancel();
    _loading = true;
    _failed = false;
    _localFailed = false;
    _next = null;
    if (!pageActive) return;
    bool current() => mounted && pageActive && id == _loadId;
    try {
      final directory = await BandDirectory.load();
      if (!current()) return;
      _directory = directory;
      if (widget.session != null) {
        await _remote(1);
        return;
      }
      final matches = await BandMatches.load();
      if (!current()) return;
      if (_matches != matches) {
        _matches?.removeListener(_matchesChanged);
        _matches = matches..addListener(_matchesChanged);
      }
      final library = BandLibrary(directory, matches, tracks: widget.tracks);
      try {
        await library.read(current);
      } on Exception {
        if (!current()) return;
        // The offline directory remains available if the local provider fails.
        library.rows.clear();
        _localFailed = true;
      }
      if (!current()) return;
      _library = library;
      _filter();
      if (!_localFailed) _recognize();
    } on Object {
      if (current()) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _recognize() async {
    final library = _library;
    final matches = _matches;
    if (library == null ||
        matches == null ||
        !matches.online ||
        _localFailed ||
        widget.session != null ||
        _paused) {
      return;
    }
    final id = ++_scan;
    bool active() => mounted && pageActive && id == _scan && matches.online;
    try {
      await for (final candidate in library.candidates(active)) {
        if (!active()) break;
        final albums = await candidate.albums();
        if (!active()) break;
        final facts = await recognizeBand(
          ArtistInfoClient.instance,
          candidate.name,
          albums,
          active: active,
        );
        if (!active()) break;
        await matches.record(candidate.name, candidate.count, facts);
      }
    } on Exception {
      if (active()) setState(() => _paused = true);
    }
  }

  void _reset() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients) return;
      if (widget.controller.offset != 0) widget.controller.jumpTo(0);
    });
    if (widget.session != null) {
      if (_directory != null && pageActive) {
        unawaited(_remote(1));
      } else {
        _loading = true;
      }
    } else if (_library != null && !_loading) {
      _filter();
    }
  }

  void _filter() {
    final library = _library!;
    final hits = library.search(widget.query, _category, _local);
    setState(() {
      _items = [
        for (final hit in hits)
          (
            row: library.rows[hit.band] ?? BandRow(hit.band),
            matched: hit.matched,
          ),
      ];
      _total = _items.length;
      _loading = false;
      _failed = _local && _localFailed;
    });
  }

  Future<void> _remote(int page) async {
    _cancel();
    final abort = _abort = Completer<void>();
    final ticket = _request;
    final session = widget.session!;
    setState(() {
      _loading = true;
      _failed = false;
      if (page == 1) {
        _items = [];
        _total = 0;
        _next = null;
      }
    });
    try {
      final result = await session.catalog.browse(
        kind: LinkCatalogKind.bands,
        page: page,
        query: widget.query,
        bandCategory: _category,
        directory: !_local,
        abort: abort.future,
      );
      if (!mounted || ticket != _request) return;
      if (result.page != page && page > 1) {
        await _remote(1);
        return;
      }
      final rows = <_Tile>[
        for (final entry in result.entries)
          (
            row: BandRow.fromPeer(_directory!, session, entry),
            matched:
                widget.query.isNotEmpty &&
                    !bandKey(entry.title).contains(bandKey(widget.query))
                ? entry.subtitle.split(' · ').first
                : null,
          ),
      ];
      setState(() {
        _items.addAll(rows);
        _total = result.total;
        _next = result.hasNext && rows.isNotEmpty ? page + 1 : null;
      });
    } on Exception {
      if (mounted && ticket == _request) setState(() => _failed = true);
    } finally {
      if (mounted && ticket == _request) {
        _abort = null;
        setState(() => _loading = false);
      }
    }
  }

  void _scope(bool local) {
    if (local == _local) return;
    setState(() {
      _local = local;
      if (!_local && _category == extraBands) _category = '';
    });
    _reset();
  }

  Future<void> _toggleOnline() async {
    final matches = _matches;
    if (matches == null) return;
    final l = context.l10n;
    if (!matches.online) {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.bandConsent),
          content: SingleChildScrollView(child: Text(l.bandPrivacy)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.bandEnable),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _paused = false);
    try {
      await matches.enable(!matches.online);
    } on Exception {
      if (mounted) showEchoToast(context, l.libraryActionFailed);
    }
  }

  void _open(_Tile tile, {bool lineup = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    final row = tile.row;
    if (row.count > 0 && !lineup) {
      widget.onOpen(row);
    } else {
      openBandProfile(
        context,
        row,
        directory: _directory!,
        onArtist: widget.onArtist,
        online: _matches?.online == true,
        noSongs: row.count == 0 && !_localFailed,
        matched: tile.matched,
      );
    }
  }

  void _selectCategory(String category) {
    if (_category == category) return;
    setState(() => _category = category);
    _reset();
  }

  Future<void> _showCategories() async {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final counts = <String, int>{};
    // The local index is complete. A PC page or a ranked search result
    // cannot tell us how many hits another category would have.
    final library = _library;
    if (library != null &&
        widget.session == null &&
        !_loading &&
        (!_local || !_localFailed) &&
        widget.query.trim().isEmpty) {
      final groups = _local ? library.rows.keys : library.directory.bands;
      counts[''] = groups.length;
      for (final band in groups) {
        counts[band.category] = (counts[band.category] ?? 0) + 1;
      }
    }
    final categories = ['', ...bandCategories, if (_local) extraBands];
    final result = await showBandSheet<String>(
      context,
      title: l.filters,
      rows: (sheet) => [
        for (final category in categories)
          ListTile(
            minTileHeight: 50,
            selected: category == _category,
            selectedColor: c.fg,
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    bandCategoryLabel(l, category),
                    style: TextStyle(
                      color: c.fg,
                      fontSize: 16,
                      fontWeight: category == _category
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (counts.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(
                    '${counts[category] ?? 0}',
                    style: TextStyle(color: c.fg2, fontSize: 13),
                  ),
                ],
              ],
            ),
            trailing: category == _category
                ? Icon(Icons.check_rounded, color: c.fg)
                : null,
            onTap: () => Navigator.pop(sheet, category),
          ),
      ],
    );
    if (mounted && result != null) _selectCategory(result);
  }

  Widget _header(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final active = _category.isNotEmpty;
    final title = bandCategoryLabel(l, _category);
    final online = _matches?.online == true;
    final showTotal = !_loading || _items.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextSwitch(
                    segments: [
                      (
                        widget.scope ?? l.localLibrary,
                        _local && showTotal ? '$_total' : null,
                      ),
                      (
                        l.bandDirectory,
                        !_local && showTotal ? '$_total' : null,
                      ),
                    ],
                    index: _local ? 0 : 1,
                    onChanged: (i) => _scope(i == 0),
                  ),
                ),
              ),
              IconButton(
                tooltip: title,
                icon: Icon(
                  active ? Icons.filter_alt_rounded : Icons.filter_list_rounded,
                  size: 22,
                  color: active ? c.fg : c.fg2,
                ),
                onPressed: _showCategories,
              ),
              if (widget.session == null)
                EchoIconButton(
                  icon: online
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_outlined,
                  iconSize: 21,
                  color: online ? c.fg : c.fg3,
                  label: online ? l.bandOnlineOff : l.bandOnline,
                  onTap: _matches == null ? null : _toggleOnline,
                ),
            ],
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 5),
              child: InputChip(
                label: Text(title),
                backgroundColor: c.surfaceHigh,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                deleteIcon: const Icon(Icons.close_rounded, size: 16),
                deleteButtonTooltipMessage: l.clearFilters,
                onDeleted: () => _selectCategory(''),
              ),
            ),
          if (_paused && online)
            TextButton.icon(
              onPressed: () {
                setState(() => _paused = false);
                _recognize();
              },
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l.bandPaused),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final searching = widget.query.trim().isNotEmpty;
    final filtered = _category.isNotEmpty;
    final count = _items.length;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Material(
            type: MaterialType.transparency,
            child: _header(context),
          ),
        ),
        if (_failed && _next == null)
          EchoEmptyState(
            title: l.localLibraryLoadFailed,
            action: l.retry,
            onAction: _start,
          ).sliver()
        else if (count == 0 && _loading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(42),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (count == 0)
          EchoEmptyState(
            icon: Icons.groups_rounded,
            title: searching || filtered
                ? l.searchNoResultsTitle(
                    searching ? widget.query : bandCategoryLabel(l, _category),
                  )
                : l.bandEmpty,
            detail: !searching && !filtered && widget.session == null
                ? l.bandEmptyHint
                : null,
            action: filtered
                ? l.clearFilters
                : _local
                ? l.bandBrowse
                : l.clearSearch,
            onAction: filtered
                ? () => _selectCategory('')
                : _local
                ? () => _scope(false)
                : widget.onClear,
            secondary: searching && (filtered || _local)
                ? l.clearSearch
                : filtered && _local
                ? l.bandBrowse
                : null,
            onSecondary: searching ? widget.onClear : () => _scope(false),
          ).sliver()
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.crossAxisExtent;
                final scale = math.max(
                  1.0,
                  MediaQuery.textScalerOf(context).scale(16) / 16,
                );
                final columns = width < 306 * scale
                    ? 1
                    : (width / (198 * scale)).floor().clamp(2, 6);
                final top = _items.first.row.count;
                final mostSongs = count > 1 && top > _items[1].row.count;
                // Keep the first row stable as PC result pages append.
                final lead =
                    columns == 2 &&
                    (_total == 1 || mostSongs || top > 0 && _total.isOdd);
                final offset = lead ? 1 : 0;
                return SliverList.builder(
                  itemCount: offset + ((count - offset) / columns).ceil(),
                  itemBuilder: (context, i) {
                    final first = i == 0 && lead;
                    final from = first ? 0 : offset + (i - offset) * columns;
                    final n = math.min(first ? 1 : columns, count - from);
                    final large =
                        first || columns == 1 || columns == 2 && n == 1;
                    final height = (large ? 188.0 : 154.0) * scale;
                    final maxCount = _items[from].row.count;
                    // A narrow screen keeps two readable columns. Wider rows
                    // distribute the spare width by the track count.
                    int weight(int index) {
                      if (columns < 3 || maxCount < 1) return 100;
                      return 100 +
                          (30 *
                                  math.sqrt(
                                    (_items[index].row.count / maxCount).clamp(
                                      0,
                                      1,
                                    ),
                                  ))
                              .round();
                    }

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SizedBox(
                        height: height,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var j = 0; j < n; j++) ...[
                              if (j > 0) const SizedBox(width: 10),
                              Expanded(
                                flex: weight(from + j),
                                child: _poster(_items[from + j], large),
                              ),
                            ],
                            if (n < columns && !first && columns >= 3)
                              Spacer(flex: 100 * (columns - n)),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        if (_next case final next?)
          if (_failed)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton(
                  onPressed: () => _remote(next),
                  child: Text(l.retry),
                ),
              ),
            )
          else if (_loading)
            const SliverToBoxAdapter(child: LinearProgressIndicator())
          else
            SliverPageLoader(
              key: ValueKey((_request, next)),
              load: () {
                if (_next == next && !_loading && pageActive) {
                  unawaited(_remote(next));
                }
              },
            ),
      ],
    );
  }

  Widget _poster(_Tile tile, bool large) {
    final row = tile.row;
    return BandPoster(
      key: ValueKey(row.band.id),
      row: row,
      matched: tile.matched,
      featured: large,
      online: _matches?.online == true,
      onTap: () => _open(tile),
      onLineup: row.count > 0 && row.band.members.isNotEmpty
          ? () => _open(tile, lineup: true)
          : null,
      onLongPress: row.count > 0 && _matches != null
          ? () =>
                showBandActions(context, row.band.name, _directory!, _matches!)
          : null,
    );
  }
}
