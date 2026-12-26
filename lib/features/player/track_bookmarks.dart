import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import 'moment_name_dialog.dart';
import 'player_controller.dart';
import 'player_sheet.dart';

class TrackBookmarks extends StatefulWidget {
  const TrackBookmarks({
    super.key,
    required this.player,
    required this.trackId,
    required this.enabled,
  });
  final PlayerController player;
  final String trackId;
  final bool enabled;

  @override
  State<TrackBookmarks> createState() => _TrackBookmarksState();
}

class _TrackBookmarksState extends State<TrackBookmarks> {
  static const _tools = LocalLibraryTools();
  final _rows = <LibraryToolRow>[];
  bool _busy = false, _more = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    final offset = append ? _rows.length : 0;
    setState(() => _busy = true);
    try {
      final page = await _tools.bookmarks(widget.trackId, offset);
      if (!mounted) return;
      if (!append) _rows.clear();
      _rows.addAll(page.take(40));
      _more = page.length > 40;
      _failed = false;
    } on Exception {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _stamp(int ms) =>
      '${formatDuration(Duration(milliseconds: ms))}.${ms % 1000 ~/ 100}';

  Future<void> _edit({LibraryToolRow? point, bool remove = false}) async {
    if (_busy) return;
    final l = context.l10n;
    // Capture the position before the dialog opens, even if playback continues.
    final duration = widget.player.duration.inMilliseconds;
    if (point == null && (!widget.enabled || duration <= 0)) return;
    final position =
        point?['positionMs'] as int? ??
        widget.player.position.inMilliseconds.clamp(0, duration - 1);
    final existing =
        point ??
        _rows.where((row) => row['positionMs'] == position).firstOrNull;
    final name = existing?['label'] as String? ?? _stamp(position);
    Future<void> write(String? label) async {
      try {
        await _tools.editBookmark(
          widget.trackId,
          position,
          existing: existing,
          label: label,
        );
      } on PlatformException catch (error) {
        if (error.code != 'bookmarkChanged') rethrow;
        // The name on screen is stale. Close the editor and fetch the new one.
        if (mounted) showEchoToast(context, l.pointChanged);
      }
    }

    if (remove) {
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.pointDelete),
          content: Text(name),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(l.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l.pointDelete),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);
      try {
        await write(null);
      } on Exception {
        if (mounted) showEchoToast(context, l.libraryActionFailed);
      } finally {
        _busy = false;
      }
    } else {
      final saved = await showMomentNameDialog(
        context,
        title: existing == null ? l.pointSave : l.pointRename,
        initial: name,
        save: write,
      );
      if (!saved) return;
    }
    if (mounted) await _load();
  }

  Future<void> _play(LibraryToolRow point) async {
    final playback = LocalPlayback.device;
    if (playback == null || _busy) return;
    try {
      await widget.player.startLocal(
        () => playback.playMoment('', point['id'] as String),
      );
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.bookmark_add_outlined),
          title: Text(l.pointSave),
          enabled: widget.enabled && !_busy,
          onTap: () => _edit(),
        ),
        if (_rows.isNotEmpty) SheetLabel(l.parityBookmarks),
        for (final point in _rows)
          ListTile(
            key: ValueKey(point['id']),
            title: Text(
              point['label'] as String,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(_stamp(point['positionMs'] as int)),
            onTap: () => _play(point),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l.pointRename,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: _busy ? null : () => _edit(point: point),
                ),
                IconButton(
                  tooltip: l.pointDelete,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _busy
                      ? null
                      : () => _edit(point: point, remove: true),
                ),
              ],
            ),
          ),
        if (_more || _failed)
          TextButton(
            onPressed: _busy ? null : () => _load(append: !_failed),
            child: Text(_failed ? l.retry : l.loadMore),
          ),
      ],
    );
  }
}
