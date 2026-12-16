import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/select_mark.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'device_track.dart';
import 'track.dart';
import 'track_tile.dart';
import '../../design/page_surface.dart';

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
/// shown locked. Pops with the chosen track IDs in the order they were ticked.
class PlaylistTrackPicker extends StatefulWidget {
  /// Picks from the device library for playlist [playlistId].
  PlaylistTrackPicker({
    super.key,
    required LocalMusicLibrary library,
    required String playlistId,
    required this.title,
  }) : load = _deviceLoader(library, playlistId);

  /// Picks from any paged source, for example a sample catalog.
  const PlaylistTrackPicker.from({
    super.key,
    required this.load,
    required this.title,
  });

  final TrackPickLoader load;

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
  final _picked = <String>{};
  final _present = <String>{};
  List<Track> _rows = [];
  Timer? _debounce;
  int? _next = 0;
  int _generation = 0;
  bool _loading = false, _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final offset = more ? _next : 0;
    if (offset == null || (more && _loading)) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.load(_search.text.trim(), offset, _pageSize);
      if (!mounted || generation != _generation) return;
      setState(() {
        _present.addAll(page.present);
        _rows = [if (more) ..._rows, ...page.tracks];
        _next = page.nextOffset;
      });
    } on Exception {
      if (mounted && generation == _generation) setState(() => _failed = true);
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _query(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _next = 0;
      unawaited(_load());
    });
  }

  void _toggle(Track track) {
    if (_present.contains(track.id)) return;
    setState(() {
      if (!_picked.remove(track.id)) _picked.add(track.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final pad = MediaQuery.paddingOf(context);
    return PageSurface(
      child: Column(
        children: [
          SizedBox(height: pad.top),
          SizedBox(
            height: 52,
            child: Row(
              children: [
                const SizedBox(width: 4),
                EchoIconButton(
                  icon: Icons.chevron_left_rounded,
                  iconSize: 32,
                  label: l10n.back,
                  onTap: () => Navigator.of(context).maybePop(),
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
                  onTap: _picked.isEmpty
                      ? null
                      : () => Navigator.pop(context, _picked.toList()),
                  semanticLabel: l10n.playlistAddCount(_picked.length),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Text(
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
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: EchoSearchField(
              controller: _search,
              hint: l10n.searchLibrary,
              onChanged: _query,
              maxLength: 256,
            ),
          ),
          // 失败重试、空结果与列表之间淡入淡出。
          Expanded(
            child: Swap(
              child: _failed && _rows.isEmpty
                  ? Center(
                      key: const ValueKey('failed'),
                      child: TextButton(
                        onPressed: _load,
                        child: Text(l10n.retry),
                      ),
                    )
                  : !_loading && _rows.isEmpty
                  ? Align(
                      key: const ValueKey('empty'),
                      alignment: const Alignment(0, -.5),
                      child: EchoEmptyState(
                        icon: Icons.search_rounded,
                        title: l10n.libraryNoEntries,
                      ),
                    )
                  : ListView.builder(
                      key: const ValueKey('list'),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.only(bottom: pad.bottom + 12),
                      itemExtent: TrackTile.extent,
                      itemCount: _rows.length + (_next == null ? 0 : 1),
                      itemBuilder: (context, i) {
                        if (i >= _rows.length) {
                          if (_failed) {
                            return TextButton(
                              onPressed: () => _load(more: true),
                              child: Text(l10n.retry),
                            );
                          }
                          if (!_loading) {
                            scheduleMicrotask(() => _load(more: true));
                          }
                          return const Center(
                            child: SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        }
                        final track = _rows[i];
                        final locked = _present.contains(track.id);
                        return Opacity(
                          opacity: locked ? .45 : 1,
                          child: TrackTile(
                            track: track,
                            isCurrent: false,
                            playing: false,
                            rightPadding: 4,
                            onTap: () => _toggle(track),
                            trailing: SelectMark(
                              selected: _picked.contains(track.id),
                              locked: locked,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
