import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/press_highlight.dart';
import '../../design/search_field.dart';
import '../../design/presence.dart';
import '../../design/sheet_frame.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'playlist_cover.dart';

/// A playlist the user can add tracks to, as one row of [PlaylistPicker].
@immutable
class PlaylistTarget {
  const PlaylistTarget({
    required this.id,
    required this.title,
    required this.count,
    required this.covers,
    this.contains,
  });

  final String id, title;
  final int count;

  /// Up to four covers for the collage; empty shows the blank-playlist tile.
  final List<CoverArt> covers;

  /// How many of the pending tracks the playlist already holds; null when unknown.
  final int? contains;
}

/// Bottom-sheet list of editable playlists, most recently changed first, with
/// "new playlist" pinned as the first row.
/// Pops with a playlist ID, or an empty string for "new playlist".
class PlaylistPicker extends StatefulWidget {
  const PlaylistPicker({
    super.key,
    required this.pending,
    required this.load,
    this.liked,
  });

  /// Popped when the user picks the default 「我喜欢」 playlist.
  static const likedId = 'echo:liked';

  /// How many tracks are about to be added.
  final int pending;

  /// Reads the editable playlists, with how many of the tracks each holds.
  final Future<List<PlaylistTarget>> Function() load;

  /// Reads the default 「我喜欢」 playlist, pinned under "new playlist" with the
  /// heart cover. Null when the library has none.
  final Future<PlaylistTarget> Function()? liked;

  @override
  State<PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<PlaylistPicker> {
  static const _searchFrom = 8;
  late Future<List<PlaylistTarget>> _rows = _read();

  /// 「我喜欢」排在最前，和其余歌单一起读，读完一起出现。
  Future<List<PlaylistTarget>> _read() async {
    final liked = widget.liked;
    final rows = await Future.wait([
      widget.load(),
      if (liked != null) liked().then((row) => [row]),
    ]);
    return [...?rows.elementAtOrNull(1), ...rows.first];
  }

  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _full(PlaylistTarget row) =>
      row.contains != null && row.contains! >= widget.pending;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final height = MediaQuery.sizeOf(context).height;
    return SheetFrame(
      title: l10n.addToPlaylist,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height * .56),
          child: FutureBuilder<List<PlaylistTarget>>(
            future: _rows,
            builder: (context, snapshot) {
              final rows = snapshot.data;
              final query = _query.toLowerCase();
              final shown = rows == null || query.isEmpty
                  ? rows ?? const <PlaylistTarget>[]
                  : rows
                        .where((row) => row.title.toLowerCase().contains(query))
                        .toList();
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (rows != null && rows.length >= _searchFrom)
                    Presence(
                      appear: true,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: EchoSearchField(
                          controller: _search,
                          hint: l10n.playlistSearch,
                          onChanged: (value) =>
                              setState(() => _query = value.trim()),
                        ),
                      ),
                    ),
                  _Row(
                    onTap: () => Navigator.pop(context, ''),
                    semanticLabel: l10n.newPlaylist,
                    cover: DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.fg.withValues(alpha: c.isDark ? .1 : .06),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(Icons.add_rounded, size: 22, color: c.fg2),
                    ),
                    title: l10n.newPlaylist,
                  ),
                  // 重试、读取中、空态与歌单列表之间淡入淡出，弹层高度一并过渡。
                  Flexible(
                    child: Swap(
                      resize: true,
                      alignment: Alignment.topCenter,
                      child: snapshot.hasError
                          ? TextButton(
                              key: const ValueKey('failed'),
                              onPressed: () => setState(() => _rows = _read()),
                              child: Text(l10n.retry),
                            )
                          : rows == null
                          ? const Padding(
                              key: ValueKey('loading'),
                              padding: EdgeInsets.all(20),
                              child: SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : rows.isEmpty
                          ? EchoEmptyState(
                              key: const ValueKey('empty'),
                              dense: true,
                              title: l10n.playlistNoTargets,
                            )
                          : ListView.builder(
                              key: const ValueKey('list'),
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              itemCount: shown.length,
                              itemBuilder: (context, i) => _TargetRow(
                                row: shown[i],
                                full: _full(shown[i]),
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.row, required this.full});
  final PlaylistTarget row;
  final bool full;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final some = row.contains ?? 0;
    final detail = [
      l10n.trackCount(row.count),
      if (full)
        l10n.playlistContainsAll
      else if (some > 0)
        l10n.playlistContainsSome(some),
    ].join(' · ');
    return Opacity(
      opacity: full ? .45 : 1,
      child: _Row(
        onTap: full ? null : () => Navigator.pop(context, row.id),
        semanticLabel: '${row.title}，$detail',
        cover: PlaylistCover(
          covers: row.covers,
          radius: 9,
          favorites: row.id == PlaylistPicker.likedId,
        ),
        title: row.title,
        detail: detail,
        trailing: full
            ? Icon(Icons.check_rounded, size: 20, color: c.fg2)
            : null,
      ),
    );
  }
}

/// 一行：44 的方形小图、名称和可选的一行说明。新建和歌单共用，左缘对齐。
class _Row extends StatelessWidget {
  const _Row({
    required this.onTap,
    required this.semanticLabel,
    required this.cover,
    required this.title,
    this.detail,
    this.trailing,
  });

  final VoidCallback? onTap;
  final String semanticLabel, title;
  final Widget cover;
  final String? detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              SizedBox.square(dimension: 44, child: cover),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: c.fg,
                      ),
                    ),
                    if (detail case final detail?) ...[
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        style: TextStyle(fontSize: 12.5, color: c.fg3),
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
