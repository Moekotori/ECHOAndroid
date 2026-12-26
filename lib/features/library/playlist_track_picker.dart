import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/page_surface.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/select_mark.dart';
import '../../l10n/localization.dart';
import 'device_track.dart';
import 'track.dart';
import 'track_tile.dart';

/// One page of songs to pick from. [present] holds the IDs on this page that
/// the playlist already has; [nextOffset] is null on the last page.
typedef TrackPickPage = ({
  List<Track> tracks,
  Set<String> present,
  int? nextOffset,
});

typedef TrackPickLoader =
    Future<TrackPickPage> Function(String query, int offset, int limit);

/// Multi-select of songs for adding to a playlist. Songs already in it are
/// shown locked. Returns track IDs in selection order within each successful batch.
class PlaylistTrackPicker extends StatefulWidget {
  /// Picks from the device library for playlist [playlistId].
  PlaylistTrackPicker({
    super.key,
    required LocalMusicLibrary library,
    required String playlistId,
    required this.title,
    this.onAdd,
  }) : load = _deviceLoader(library, playlistId);

  /// Picks from any paged source, for example a sample catalog.
  const PlaylistTrackPicker.from({
    super.key,
    required this.load,
    required this.title,
    this.onAdd,
  });

  final TrackPickLoader load;

  /// Returns the IDs confirmed in the playlist. Keep all others for retry.
  final Future<Set<String>> Function(List<Track> tracks)? onAdd;

  static TrackPickLoader _deviceLoader(
    LocalMusicLibrary library,
    String playlistId,
  ) => (query, offset, limit) async {
    final page = await library.tracks(
      query: query,
      offset: offset,
      limit: limit,
    );
    final ids = [for (final track in page.tracks) track.id];
    // Locking is a hint; the native write skips duplicates regardless.
    final present = ids.isEmpty
        ? const <String>{}
        : await const LocalCollections()
              .contained(playlistId, ids)
              .catchError((Object _) => const <String>{});
    return (
      tracks: page.tracks.map(displayDeviceTrack).toList(),
      present: present,
      nextOffset: page.nextOffset,
    );
  };

  /// Name of the playlist the songs go into.
  final String title;

  @override
  State<PlaylistTrackPicker> createState() => _PlaylistTrackPickerState();
}

class _PlaylistTrackPickerState extends State<PlaylistTrackPicker> {
  static const _pageSize = 100;

  final _search = TextEditingController();
  final _picked = <String, Track>{};
  final _confirmed = <String>{};
  Set<String> _present = {};
  List<Track> _rows = [];
  Timer? _debounce;
  int? _next;
  int _generation = 0;
  String _term = '';
  bool _loading = false, _failed = false;
  bool _review = false, _saving = false, _writeFailed = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_query);
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (!mounted) return;
    final offset = more ? _next : 0;
    if (offset == null || (more && _loading)) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(_term, offset, _pageSize);
      if (!mounted || generation != _generation) return;
      setState(() {
        _present = {if (more) ..._present, ..._confirmed, ...page.present};
        _rows = [if (more) ..._rows, ...page.tracks];
        _next = page.nextOffset;
        _loading = false;
      });
    } on Exception {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  void _query() {
    final value = _search.value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    final term = value.text.trim();
    if (term == _term) return;
    // Invalidate immediately. Neither an old page nor its pending pagination
    // may become selectable while the next term is being debounced.
    _debounce?.cancel();
    setState(() {
      _generation++;
      _term = term;
      _next = null;
      _rows = [];
      _failed = false;
      _loading = true;
    });
    if (term.isEmpty) {
      unawaited(_load());
    } else {
      _debounce = Timer(const Duration(milliseconds: 220), _load);
    }
  }

  void _toggle(Track track) {
    if (_saving || !_review && _present.contains(track.id)) return;
    setState(() {
      if (_picked.remove(track.id) == null) _picked[track.id] = track;
      if (_picked.isEmpty) _review = false;
      _writeFailed = false;
    });
  }

  void _toggleReview() {
    FocusScope.of(context).unfocus();
    setState(() => _review = !_review);
  }

  Future<void> _back() async {
    if (_saving || ModalRoute.isCurrentOf(context) == false) return;
    if (_review) return _toggleReview();
    if (_picked.isNotEmpty) {
      final l = context.l10n;
      final discard = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.playlistLeavePicking(_picked.length)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l.tagDiscard),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l.playlistKeepPicking),
            ),
          ],
        ),
      );
      if (discard != true ||
          !mounted ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
    }
    Navigator.pop(context);
  }

  Future<void> _submit() async {
    if (_saving ||
        _picked.isEmpty ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final commit = widget.onAdd;
    if (commit != null) {
      FocusScope.of(context).unfocus();
      setState(() {
        _saving = true;
        _writeFailed = false;
      });
      Set<String> saved = const {};
      try {
        saved = await commit(_picked.values.toList(growable: false));
      } on Object {
        // An unconfirmed write must leave the draft intact.
      }
      if (!mounted) return;
      if (!_picked.keys.every(saved.contains)) {
        setState(() {
          final confirmed = _picked.keys.where(saved.contains).toSet();
          if (confirmed.isNotEmpty) {
            _confirmed.addAll(confirmed);
            _present.addAll(confirmed);
            _picked.removeWhere((id, _) => confirmed.contains(id));
            _review = true;
          }
          _saving = false;
          _writeFailed = true;
        });
        return;
      }
    }
    final route = ModalRoute.of(context);
    final result = [..._confirmed, ..._picked.keys];
    // A different page may have opened while the library was writing.
    if (route != null && !route.isCurrent) {
      if (route.isActive) Navigator.of(context).removeRoute(route, result);
    } else {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    return PopScope<List<String>>(
      canPop: _picked.isEmpty && !_saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_back());
      },
      child: PageSurface(
        child: Scaffold(
          backgroundColor: const Color(0x00000000),
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      const SizedBox(width: 4),
                      EchoIconButton(
                        icon: Icons.chevron_left_rounded,
                        iconSize: 32,
                        label: l10n.back,
                        onTap: _saving ? null : _back,
                      ),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -.2,
                            color: c.fg,
                          ),
                        ),
                      ),
                      Pressable(
                        scale: .94,
                        onTap: _picked.isEmpty || _saving ? null : _submit,
                        semanticLabel: _picked.isEmpty
                            ? l10n.add
                            : l10n.playlistAddCount(_picked.length),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: _saving
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  _picked.isEmpty
                                      ? l10n.add
                                      : l10n.playlistAddCount(_picked.length),
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: _picked.isEmpty ? c.fg3 : c.fg,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _review
                            ? Text(
                                l10n.playlistSelectedCount(_picked.length),
                                style: TextStyle(fontSize: 15, color: c.fg2),
                              )
                            : EchoSearchField(
                                controller: _search,
                                hint: l10n.searchLibrary,
                                maxLength: 256,
                                onSubmitted: (_) {
                                  if (_debounce?.isActive == true) {
                                    _debounce?.cancel();
                                    unawaited(_load());
                                  }
                                },
                              ),
                      ),
                      if (_picked.isNotEmpty)
                        TextButton(
                          onPressed: _saving ? null : _toggleReview,
                          child: Text(
                            _review
                                ? l10n.playlistKeepPicking
                                : l10n.playlistReviewPicked,
                          ),
                        ),
                    ],
                  ),
                ),
                if (_writeFailed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _confirmed.isEmpty
                                  ? l10n.playlistWriteFailed
                                  : l10n.playlistPendingAfterAdd(
                                      _picked.length,
                                    ),
                            ),
                          ),
                        ),
                        TextButton(onPressed: _submit, child: Text(l10n.retry)),
                      ],
                    ),
                  ),
                Expanded(child: _results(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _results(BuildContext context) {
    final l = context.l10n;
    final rows = _review ? _picked.values.toList(growable: false) : _rows;
    if (rows.isEmpty) {
      if (_loading) {
        return const Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      return Center(
        child: SingleChildScrollView(
          child: EchoEmptyState(
            icon: _failed ? Icons.refresh_rounded : Icons.search_rounded,
            title: _failed
                ? l.playlistPickFailed
                : _term.isEmpty
                ? l.libraryNoEntries
                : l.searchNoResultsTitle(_term),
            action: _failed
                ? l.retry
                : _term.isEmpty
                ? null
                : l.clearSearch,
            onAction: _failed
                ? () => _load()
                : _term.isEmpty
                ? null
                : _search.clear,
          ),
        ),
      );
    }
    final more = !_review && _next != null;
    return ListView.builder(
      key: PageStorageKey((_review, _term)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 12,
      ),
      itemExtent: TrackTile.extent,
      itemCount: rows.length + (more ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == rows.length) {
          if (_failed) {
            return TextButton(
              onPressed: () => _load(more: true),
              child: Text(l.retry),
            );
          }
          if (!_loading) {
            final generation = _generation;
            scheduleMicrotask(() {
              if (mounted && generation == _generation && !_review) {
                unawaited(_load(more: true));
              }
            });
          }
          return const Center(
            child: SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final track = rows[i];
        final locked = !_review && _present.contains(track.id);
        final selected = _picked.containsKey(track.id);
        return Semantics(
          container: true,
          excludeSemantics: true,
          checked: selected || locked,
          enabled: !locked && !_saving,
          label: [
            track.title,
            track.artist,
            if (locked) l.playlistContainsAll,
          ].join(' · '),
          onTap: locked || _saving ? null : () => _toggle(track),
          child: Opacity(
            opacity: locked ? .65 : 1,
            child: TrackTile(
              track: track,
              isCurrent: false,
              playing: false,
              rightPadding: 4,
              onTap: locked || _saving ? null : () => _toggle(track),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (locked)
                    Text(
                      l.playlistContainsAll,
                      style: TextStyle(
                        fontSize: 12,
                        color: EchoColors.of(context).fg2,
                      ),
                    ),
                  SelectMark(selected: selected, locked: locked),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
