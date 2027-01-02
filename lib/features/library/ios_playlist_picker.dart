import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import '../../design/sheet_frame.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'ios_library_model.dart';
import 'playlist_picker.dart';

/// Snapshot the destination membership before opening the sheet. iOS checks
/// both that snapshot and the optional queue revision in the write itself.
Future<bool> chooseIosPlaylist(
  BuildContext context,
  IosAudioFiles files,
  List<String> ids, {
  bool fromQueue = false,
  int? queueRevision,
}) async {
  final l = context.l10n;
  bool report(String message) {
    if (context.mounted) showEchoToast(context, message);
    return false;
  }

  try {
    final model = context
        .getInheritedWidgetOfExactType<IosLibraryScope>()
        ?.notifier;
    final List<Map> lists;
    final Set<String> available;
    if (model != null && model.loaded && !model.failed) {
      lists = model.playlists;
      available = model.index.playable.map((t) => t.id).toSet();
    } else {
      final data = await files.catalog();
      if (!context.mounted) return false;
      lists = (data['playlists'] as List? ?? const []).cast<Map>();
      available = {
        for (final row
            in (data['tracks'] as List? ?? const []).whereType<Map>())
          if (row['available'] != false) row['id'] as String,
      };
    }
    final local = ids.where(available.contains).toList(growable: false);
    if (local.isEmpty) {
      return report(
        fromQueue ? l.queueNoLocalTracks : l.addToPlaylistUnavailable,
      );
    }
    if (local.length > 10000) return report(l.playlistTooLarge);
    final skipped = ids.length - local.length;
    if (skipped > 0) {
      if (!fromQueue) return report(l.addToPlaylistUnavailable);
      if (!await confirmQueueSelection(context, local.length, skipped) ||
          !context.mounted) {
        return false;
      }
    }

    final requested = local.toSet();
    List<String> members(Map row) => (row['trackIds'] as List).cast<String>();
    final choice = await showEchoSheet<PlaylistDestination>(
      context,
      builder: (_) => PlaylistPicker.paged(
        pending: local.length,
        local: true,
        page: (query, offset) async {
          final text = query.toLowerCase();
          final matches = lists.where(
            (row) => (row['name'] as String).toLowerCase().contains(text),
          );
          final rows = matches.skip(offset).take(51).toList();
          return (
            rows: [
              for (final row in rows.take(50))
                PlaylistTarget(
                  id: row['id'] as String,
                  title: row['name'] as String,
                  count: members(row).length,
                  contains: fromQueue
                      ? null
                      : members(row).where(requested.contains).toSet().length,
                  covers: [
                    for (final key in members(row).take(4))
                      CoverArt(key.hashCode, localTrackId: key),
                  ],
                ),
            ],
            nextOffset: rows.length > 50 ? offset + 50 : null,
          );
        },
      ),
    );
    if (!context.mounted || choice == null) return false;
    final target = lists.where((row) => row['id'] == choice.id).firstOrNull;
    if (choice.id != null && target == null) {
      return report(l.addToPlaylistUnavailable);
    }
    final before = target == null ? null : members(target);
    if ((before?.length ?? 0) + local.length > 10000) {
      return report(l.playlistTooLarge);
    }
    final saved = await files.replacePlaylist(
      id: choice.id,
      name: choice.newName,
      expectedName: target?['name'] as String?,
      expectedIds: before,
      trackIds: [...?before, ...local],
      queueRevision: queueRevision,
    );
    if (saved == null) return report(l.libraryActionFailed);
    if (context.mounted) {
      showEchoToast(
        context,
        skipped > 0
            ? l.queueLocalSaved(local.length, skipped)
            : l.playlistAddedCount(local.length),
      );
    }
    return true;
  } on Exception catch (e) {
    return report(
      e is PlatformException && e.code == 'queueChanged'
          ? l.queueChanged
          : l.libraryActionFailed,
    );
  }
}
