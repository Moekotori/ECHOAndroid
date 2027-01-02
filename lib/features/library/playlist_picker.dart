import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/echo_dialog.dart';
import '../../design/empty_state.dart';
import '../../design/presence.dart';
import '../../design/press_highlight.dart';
import '../../design/search_field.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import 'playlist_cover.dart';
import 'playlist_name_sheet.dart';

Future<bool> confirmQueueSelection(
  BuildContext context,
  int local,
  int skipped,
) async {
  final l = context.l10n;
  final confirmed = await showEchoDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l.addToPlaylist),
      content: Text(l.queueLocalSelection(local, skipped)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l.addToPlaylist),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// A playlist the user can add tracks to, as one row of [PlaylistPicker].
@immutable
class PlaylistTarget {
  const PlaylistTarget({
    required this.id,
    required this.title,
    required this.count,
    required this.covers,
    this.contains,
    this.revision,
  });

  final String id, title;
  final int count;

  /// Up to four covers for the collage; empty shows the blank-playlist tile.
  final List<CoverArt> covers;

  /// How many of the pending tracks the playlist already holds; null when unknown.
  final int? contains, revision;
}

/// An explicit choice from the picker. Only the caller writes to the library.
class PlaylistDestination {
  const PlaylistDestination.existing(String playlistId, [this.row])
    : id = playlistId,
      newName = null;
  const PlaylistDestination.create(String name)
    : id = null,
      newName = name,
      row = null;

  final PlaylistTarget? row;

  final String? id;
  final String? newName;
}

typedef PlaylistTargetPage = ({List<PlaylistTarget> rows, int? nextOffset});

/// One picker for local lists and paged sources. The owner of the source
/// determines which playlists are editable. Only the caller performs writes.
class PlaylistPicker extends StatefulWidget {
  const PlaylistPicker({
    super.key,
    required this.pending,
    required Future<List<PlaylistTarget>> Function() load,
    this.liked,
  }) : _load = load,
       _page = null,
       sourceName = null,
       errorText = null,
       nameLimit = 128,
       local = true,
       allowCreate = true,
       header = null;

  const PlaylistPicker.paged({
    super.key,
    required this.pending,
    required Future<PlaylistTargetPage> Function(String query, int offset) page,
    this.sourceName,
    this.errorText,
    this.nameLimit = 100,
    this.local = false,
    this.allowCreate = true,
    this.header,
  }) : _page = page,
       _load = null,
       liked = null;

  static const likedId = 'echo:liked';

  final int pending, nameLimit;
  final bool local, allowCreate;
  final String? header;
  final String? sourceName;
  final String Function(BuildContext context, Object error)? errorText;
  final Future<List<PlaylistTarget>> Function()? _load;
  final Future<PlaylistTargetPage> Function(String query, int offset)? _page;
  final Future<PlaylistTarget> Function()? liked;

  @override
  State<PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<PlaylistPicker> {
  static const _searchFrom = 8;
  final _search = TextEditingController();
  // Preserve focus when the keyboard switches to the compact layout.
  final _contentKey = GlobalKey();
  List<PlaylistTarget> _rows = const [];
  String _query = '';
  bool _naming = false, _loading = false, _searchable = false;
  int _generation = 0, _offset = 0;
  int? _next;
  bool _haveAll = false;
  Object? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _search.addListener(_searchChanged);
    unawaited(_load(0));
  }

  Future<PlaylistTargetPage> _local() async {
    final liked = widget.liked;
    final rows = await Future.wait([
      widget._load!(),
      if (liked != null) liked().then((row) => [row]),
    ]);
    return (
      rows: [...?rows.elementAtOrNull(1), ...rows.first],
      nextOffset: null,
    );
  }

  Future<void> _load(int offset) async {
    if (!mounted || _loading && offset != 0) return;
    final generation = ++_generation;
    setState(() {
      _offset = offset;
      _loading = true;
      _error = null;
    });
    try {
      final page = await (widget._page?.call(_query, offset) ?? _local());
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = offset == 0 ? page.rows : [..._rows, ...page.rows];
        final next = page.nextOffset;
        _next = next != null && next > offset ? next : null;
        if (offset == 0 && _query.isEmpty && widget.local) {
          _haveAll = _next == null;
        }
        _searchable =
            _searchable || _rows.length >= _searchFrom || _next != null;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  void _searchChanged() {
    final value = _search.value;
    if (value.isComposingRangeValid && !value.composing.isCollapsed) return;
    final query = value.text.trim();
    if (_query == query) return;
    final paged = widget._page != null && !_haveAll;
    setState(() {
      _query = query;
      // A server filters across all pages. Drop the old rows immediately.
      if (paged) {
        _generation++;
        _rows = const [];
        _next = null;
        _error = null;
        _loading = true;
      }
    });
    if (!paged) return;
    _debounce?.cancel();
    if (query.isEmpty || widget.local) {
      unawaited(_load(0));
    } else {
      _debounce = Timer(const Duration(milliseconds: 260), () => _load(0));
    }
  }

  Future<void> _create({required bool fromQuery}) async {
    if (_naming || ModalRoute.isCurrentOf(context) == false) return;
    if (_search.text.trim() != _query) return;
    _naming = true;
    try {
      final name = fromQuery
          ? _query
          : await askPlaylistName(
              context,
              draft: _query,
              maxLength: widget.nameLimit,
              sourceName: widget.sourceName,
            );
      if (!mounted ||
          name == null ||
          name.isEmpty ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      Navigator.pop(context, PlaylistDestination.create(name));
    } finally {
      _naming = false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ime = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: ime),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 300;
          final body = Column(
            key: _contentKey,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_searchable)
                Presence(
                  appear: true,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, compact ? 6 : 0, 16, 8),
                    child: EchoSearchField(
                      controller: _search,
                      hint: context.l10n.playlistSearch,
                      maxLength: widget.nameLimit,
                    ),
                  ),
                ),
              Flexible(child: _choices(context)),
            ],
          );
          if (compact) {
            return Material(
              color: EchoColors.of(context).bg,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(18),
              ),
              child: SafeArea(top: false, child: body),
            );
          }
          return SheetFrame(
            title: widget.header ?? context.l10n.addToPlaylist,
            note: widget.sourceName,
            children: [
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .56,
                  ),
                  child: body,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _choices(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final query = _query.toLowerCase();
    final shown = query.isEmpty || widget._page != null && !_haveAll
        ? _rows
        : _rows.where((r) => r.title.toLowerCase().contains(query)).toList();
    final more = _loading || _error != null || _next != null;
    final empty = !more && shown.isEmpty;
    // Always confirm the name and server for a remote create.
    final direct =
        empty &&
        query.isNotEmpty &&
        widget.local &&
        query.length <= widget.nameLimit;
    final label = direct ? l.playlistCreateAndAdd(_query) : l.newPlaylist;
    final detail = !empty
        ? null
        : !widget.local
        ? l.playlistNoEditableTargets
        : query.isNotEmpty
        ? l.playlistNoMatch
        : null;
    final showEmpty = empty && (detail == null || !widget.allowCreate);
    final rowCount = shown.length + (widget.allowCreate ? 1 : 0);
    return ListView.builder(
      key: ValueKey(query),
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: rowCount + (more || showEmpty ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == rowCount) {
          if (showEmpty) {
            return EchoEmptyState(
              dense: true,
              title: detail ?? l.playlistNoTargets,
            );
          }
          return _footer(context);
        }
        // Keep the first match next to the search field.
        final index = query.isEmpty && widget.allowCreate ? i - 1 : i;
        if (index < 0 || index == shown.length) {
          return _Row(
            onTap: () => _create(fromQuery: direct),
            semanticLabel: detail == null ? label : '$label，$detail',
            cover: DecoratedBox(
              decoration: BoxDecoration(
                color: c.fg.withValues(alpha: c.isDark ? .1 : .06),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(Icons.add_rounded, size: 22, color: c.fg2),
            ),
            title: label,
            detail: detail,
          );
        }
        final row = shown[index];
        return _TargetRow(
          row: row,
          full: row.contains != null && row.contains! >= widget.pending,
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    final l = context.l10n;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    if (_error case final error?) {
      return EchoEmptyState(
        dense: true,
        title: widget.errorText?.call(context, error) ?? l.libraryActionFailed,
        action: l.retry,
        onAction: () => _load(_offset),
      );
    }
    final next = _next!;
    return TextButton(
      onPressed: () => _load(next),
      child: Text(l.cloudLoadMore),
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
        onTap: full
            ? null
            : () {
                if (ModalRoute.isCurrentOf(context) == false) return;
                Navigator.pop(
                  context,
                  PlaylistDestination.existing(row.id, row),
                );
              },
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.fg2),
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
