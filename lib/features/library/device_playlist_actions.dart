import 'playlist_import_review.dart';
import 'playlist_history.dart';
import 'playlist_action_sheet.dart';
import 'playlist_name_sheet.dart';
import 'playlist_picker.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../../design/cover_art.dart';
import 'device_playlist_picker.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';

final localCollectionChanges = ValueNotifier<int>(0);
const _collections = LocalCollections();

Future<bool?> toggleDeviceFavorite(BuildContext context, String id) async {
  try {
    final favorite = await _collections.toggleFavorite(id);
    localCollectionChanges.value++;
    return favorite;
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
    return null;
  }
}

/// 歌单的小封面：取歌单里一首歌的封面，没有时按歌单 ID 生成色块。
CoverArt _coverOf(String id, String? coverId) =>
    CoverArt(id.hashCode, localTrackId: coverId);

Future<(String, String)?> editDevicePlaylist(
  BuildContext context, {
  LocalCollectionEntry? entry,
  String? currentName,
}) async {
  final value = await askPlaylistName(
    context,
    current: entry == null ? null : currentName ?? entry.title,
    covers: [if (entry != null) _coverOf(entry.id, entry.coverId)],
  );
  if (value == null || !context.mounted) return null;
  return _savePlaylistName(context, value, entry);
}

Future<(String, String)?> _savePlaylistName(
  BuildContext context,
  String value,
  LocalCollectionEntry? entry,
) async {
  final l10n = context.l10n;
  try {
    final id = entry == null
        ? await _collections.create(value)
        : await _collections.rename(entry.id, value)
        ? entry.id
        : null;
    if (id == null) throw StateError('Playlist could not be saved');
    localCollectionChanges.value++;
    return (id, value);
  } on Object {
    if (context.mounted) showEchoToast(context, l10n.libraryActionFailed);
    return null;
  }
}

/// 删掉歌单。在歌单页里删（[leave]）成功后退出该页；从歌单列表长按删除时留在原地。
Future<void> deleteDevicePlaylist(
  BuildContext context,
  LocalCollectionEntry entry, {
  bool leave = true,
  String? name,
}) async {
  final confirmed = await confirmPlaylistDelete(
    context,
    name: name ?? entry.title,
    cover: CoverImage(_coverOf(entry.id, entry.coverId), radius: 10),
  );
  if (!confirmed || !context.mounted) return;
  final started = DateTime.now().millisecondsSinceEpoch;
  if (await _mutate(context, () => _collections.delete(entry.id)) &&
      context.mounted) {
    offerPlaylistUndo(
      context,
      entry.id,
      'delete',
      context.l10n.playlistDeletedNotice,
      started,
    );
    if (leave) Navigator.of(context).pop();
  }
}

/// 写入成功返回 true；失败时已提示。
Future<bool> removeDevicePlaylistTrack(
  BuildContext context,
  String id,
  LocalPlaylistMember member,
) => removeDevicePlaylistTracks(context, id, [member]);

/// 写入成功返回 true；失败时已提示。
Future<bool> removeFilePlaylistTrack(
  BuildContext context,
  String id,
  String trackId,
) async {
  final started = DateTime.now().millisecondsSinceEpoch;
  final changed = await _mutate(
    context,
    () => _collections.remove(id, trackId),
  );
  if (changed && context.mounted) {
    offerPlaylistUndo(
      context,
      id,
      'remove',
      context.l10n.playlistRemovedCount(1),
      started,
    );
  }
  return changed;
}

Future<void> copyDevicePlaylist(
  BuildContext context,
  String id, {
  bool currentView = false,
  String query = '',
  Map<String, Object?>? browse,
}) async {
  final name = await askPlaylistName(context);
  if (name == null || !context.mounted) return;
  await _mutate(
    context,
    () async =>
        (currentView
            ? await _collections.copyView(id, name, query, browse)
            : await _collections.copyPlaylist(id, name)) !=
        null,
  );
}

Future<String?> changeDevicePlaylistCover(
  BuildContext context,
  String id,
) async {
  try {
    final cover = await const LocalLibraryFiles().changePlaylistCover(id);
    if (cover != null) localCollectionChanges.value++;
    return cover;
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
    return null;
  }
}

/// Removes several tracks in one write. Returns true when anything was removed.
Future<bool> removeDevicePlaylistTracks(
  BuildContext context,
  String id,
  List<LocalPlaylistMember> members,
) async {
  final l10n = context.l10n;
  final started = DateTime.now().millisecondsSinceEpoch;
  var removed = 0;
  final changed = await _mutate(context, () async {
    removed = await _collections.removeMembers(id, members);
    return removed > 0;
  });
  if (changed && context.mounted) {
    offerPlaylistUndo(
      context,
      id,
      'remove',
      l10n.playlistRemovedCount(removed),
      started,
    );
  }
  return changed;
}

/// Lets the user pick (or create) a playlist and appends [trackIds] to it.
/// Returns true when at least one track was added.
Future<bool> chooseDevicePlaylist(
  BuildContext context,
  List<String> trackIds, {
  bool fromQueue = false,
}) async {
  if (trackIds.isEmpty) return false;
  if (trackIds.length > 10000) {
    showEchoToast(context, context.l10n.playlistTooLarge);
    return false;
  }
  try {
    return await _chooseDevicePlaylist(context, trackIds, fromQueue);
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(context, playlistFailure(context.l10n, error));
    }
    return false;
  }
}

Future<bool> _chooseDevicePlaylist(
  BuildContext context,
  List<String> trackIds,
  bool fromQueue,
) async {
  final savingQueue =
      fromQueue && defaultTargetPlatform == TargetPlatform.android;
  if (savingQueue) {
    final local = await _collections.playlistQueueTracks(trackIds);
    if (!context.mounted) return false;
    if (local.isEmpty) {
      showEchoToast(context, context.l10n.queueNoLocalTracks);
      return false;
    }
    final skipped = trackIds.length - local.length;
    if (skipped > 0) {
      final l = context.l10n;
      final confirmed = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l.addToPlaylist),
          content: Text(l.queueLocalSelection(local.length, skipped)),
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
      if (confirmed != true || !context.mounted) return false;
    }
    trackIds = local;
  }
  final likedTitle = context.l10n.likedPlaylist;
  final selection = await pickLocalPlaylist(
    context,
    trackIds: trackIds,
    allowRepeats: savingQueue,
    liked: () => _likedTarget(trackIds, likedTitle),
  );
  if (!context.mounted || selection == null) return false;
  if (selection.id == PlaylistPicker.likedId) {
    return addTracksToDeviceLiked(context, trackIds.toSet().toList());
  }
  if (savingQueue) {
    if ((selection.row?.count ?? 0) + trackIds.length > 10000) {
      showEchoToast(context, context.l10n.playlistTooLarge);
      return false;
    }
    final result = await _collections.saveQueue(
      trackIds,
      id: selection.id,
      name: selection.newName,
    );
    if (result.added > 0) localCollectionChanges.value++;
    if (context.mounted) {
      final l = context.l10n;
      showEchoToast(
        context,
        result.added == 0
            ? l.queueNoLocalTracks
            : result.skipped > 0
            ? l.queueLocalSaved(result.added, result.skipped)
            : l.playlistAddedCount(result.added),
      );
    }
    return result.added > 0;
  }
  if (selection.id case final id?) {
    return addTracksToDevicePlaylist(context, id, trackIds);
  }
  try {
    final result = await _collections.createWithTracks(
      selection.newName!,
      trackIds,
    );
    if (result.added > 0) localCollectionChanges.value++;
    if (context.mounted) {
      final l = context.l10n;
      showEchoToast(
        context,
        result.added == 0
            ? l.queueNoLocalTracks
            : result.skipped > 0
            ? l.queueLocalSaved(result.added, result.skipped)
            : l.playlistAddedCount(result.added),
      );
    }
    return result.added > 0;
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(context, playlistFailure(context.l10n, error));
    }
    return false;
  }
}

/// 选歌单时最多逐首查这么多首是否已收藏；更多时不标「已加入」。
const _likedLookup = 50;

/// 默认歌单「我喜欢」就是本机收藏：首数取收藏总数，[trackIds] 里已收藏的算已加入。
Future<PlaylistTarget> _likedTarget(List<String> trackIds, String title) async {
  final page = await _collections.page(LocalCollectionKind.liked);
  final contains = trackIds.length > _likedLookup
      ? null
      : (await Future.wait(
          trackIds.map(_collections.isFavorite),
        )).where((liked) => liked).length;
  return PlaylistTarget(
    id: PlaylistPicker.likedId,
    title: title,
    count: page.total,
    contains: contains,
    covers: const [],
  );
}

/// 大批量在 Room 事务内一次写入，避免逐首跨平台查询。
Future<bool> addTracksToDeviceLiked(
  BuildContext context,
  List<String> trackIds,
) async {
  final l10n = context.l10n;
  var added = 0, present = 0;
  try {
    if (trackIds.length > _likedLookup) {
      final result = await _collections.addFavorites(trackIds);
      added = result.added;
      present = result.present;
    } else {
      for (final id in trackIds) {
        if (await _collections.isFavorite(id)) {
          present++;
        } else if (await _collections.toggleFavorite(id)) {
          added++;
        }
      }
    }
  } on Exception {
    // 已收藏的保留；下面按失败提示。
    if (added > 0) localCollectionChanges.value++;
    if (context.mounted) showEchoToast(context, l10n.libraryActionFailed);
    return added > 0;
  }
  if (added > 0) localCollectionChanges.value++;
  if (!context.mounted) return added > 0;
  showEchoToast(
    context,
    added > 0
        ? trackIds.length == 1
              ? l10n.libraryTrackAdded
              : l10n.playlistAddedCount(added)
        : present > 0
        ? l10n.playlistAlreadyHas
        : l10n.libraryActionFailed,
  );
  return added > 0;
}

/// Appends [trackIds] to playlist [id] and reports how many were new.
Future<bool> addTracksToDevicePlaylist(
  BuildContext context,
  String id,
  List<String> trackIds,
) async {
  try {
    final result = await _appendTracks(context, id, trackIds);
    return result.added > 0;
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(context, playlistFailure(context.l10n, error));
    }
    return false;
  }
}

/// The picker keeps unconfirmed songs for retry. Only a partial write needs
/// an additional read because the platform normally reports counts, not IDs.
Future<Set<String>> addPickedTracksToDevicePlaylist(
  BuildContext context,
  String id,
  List<String> trackIds,
) async {
  final result = await _appendTracks(context, id, trackIds, fromPicker: true);
  final confirmed = result.added + result.present;
  if (confirmed == trackIds.length) return trackIds.toSet();
  if (confirmed == 0) return const {};
  return _collections.contained(id, trackIds);
}

Future<LocalPlaylistAddResult> _appendTracks(
  BuildContext context,
  String id,
  List<String> trackIds, {
  bool fromPicker = false,
}) async {
  final l10n = context.l10n;
  final result = await _collections.addAll(id, trackIds);
  if (result.added > 0) localCollectionChanges.value++;
  // Failed picker writes have an inline message and a retry button.
  if (!context.mounted ||
      (fromPicker && result.added + result.present != trackIds.length)) {
    return result;
  }
  if (result.added > 0) {
    showEchoToast(
      context,
      trackIds.length == 1
          ? l10n.libraryTrackAdded
          : l10n.playlistAddedCount(result.added),
    );
  } else if (result.present > 0) {
    showEchoToast(context, l10n.playlistAlreadyHas);
  } else {
    showEchoToast(context, l10n.libraryActionFailed);
  }
  return result;
}

Future<bool> _mutate(
  BuildContext context,
  Future<bool> Function() change,
) async {
  try {
    if (await change()) {
      localCollectionChanges.value++;
      return true;
    }
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(context, playlistFailure(context.l10n, error));
    }
    return false;
  }
  if (context.mounted) showEchoToast(context, context.l10n.libraryActionFailed);
  return false;
}

Future<void> importM3uPlaylist(BuildContext context) async {
  const files = LocalLibraryFiles();
  try {
    final preview = await files.pickPlaylist();
    if (preview == null) return;
    final session = preview['session'] as int;
    String? replaced;
    var started = 0;
    try {
      if (!context.mounted) return;
      final library = LocalMusicLibrary.device;
      if (library == null) return;
      final accepted = await Navigator.push<Object>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              PlaylistImportReview(preview: preview, library: library),
        ),
      );
      if (!context.mounted) return;
      if (accepted == true) {
        await files.importPlaylist(session);
      } else if (accepted is Map<String, Object?>) {
        started = DateTime.now().millisecondsSinceEpoch;
        if (accepted['mode'] == 'replace') {
          replaced = accepted['target'] as String;
        }
        await files.importPlaylist(session, accepted);
      } else {
        return;
      }
    } finally {
      await files.discardPlaylist(session);
    }
    localCollectionChanges.value++;
    if (context.mounted) {
      if (replaced == null) {
        showEchoToast(context, context.l10n.playlistM3uImported);
      } else {
        offerPlaylistUndo(
          context,
          replaced,
          'replace',
          context.l10n.playlistM3uImported,
          started,
        );
      }
    }
  } on Exception catch (error) {
    if (context.mounted) {
      showEchoToast(context, playlistFailure(context.l10n, error));
    }
  }
}

Future<void> exportM3uPlaylist(
  BuildContext context,
  LocalCollectionEntry entry,
  String name, {
  String query = '',
  Map<String, Object?>? browse,
  bool inPage = false,
  bool share = false,
}) async {
  const formats = {
    'M3u': 'm3u8',
    'LegacyM3u': 'm3u',
    'Pls': 'pls',
    'Xspf': 'xspf',
    'Wpl': 'wpl',
    'Asx': 'asx',
    'Json': 'json',
    'Csv': 'csv',
    'Text': 'txt',
  };
  final format = await showEchoDialog<String>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(
        share ? context.l10n.playlistShare : context.l10n.playlistExportFile,
      ),
      children: [
        for (final entry in formats.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, entry.key),
            child: Text(entry.value.toUpperCase()),
          ),
      ],
    ),
  );
  if (format == null || !context.mounted) return;
  try {
    final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    if (await const LocalLibraryFiles().exportPlaylist(
          entry.id,
          '$safeName.${formats[format]}',
          query: query,
          browse: browse,
          inPage: inPage,
          format: format,
          share: share,
        ) &&
        context.mounted &&
        !share) {
      showEchoToast(context, context.l10n.libraryDocumentSaved);
    }
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }
}
