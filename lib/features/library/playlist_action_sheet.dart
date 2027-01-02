import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/sheet_button.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';

enum PlaylistAction {
  play,
  shuffle,
  enqueue,
  folder,
  missing,
  add,
  select,
  order,
  export,
  care,
  subscriptions,
  shortcut,
  nfc,
  rules,
  pinHome,
  copy,
  cover,
  share,
  rename,
  delete,
}

/// 歌单的操作抽屉：头部是 [cover]、歌单名和一行 [detail]（曲目数等），
/// 下面一列操作，删除用警示色。
///
/// 在歌单列表里长按时 [inPage] 为 false，只给不依赖歌单页的操作。
/// 曲库不支持多选或导出时用 [canSelect]、[canExport] 隐去对应行。
Future<PlaylistAction?> showPlaylistActions(
  BuildContext context, {
  required String title,
  Widget? cover,
  String? detail,
  bool canPin = false,
  bool canWriteNfc = false,
  bool inPage = true,
  bool canSelect = true,
  bool canExport = true,
  bool canManageMissing = false,
  bool canAdd = true,
  bool canOrder = true,
  bool canRename = true,
  bool canCopy = false,
  bool canChangeCover = false,
  bool canShare = false,
  bool? pinnedToHome,
  bool canPlay = false,
  bool canOrganize = false,
  bool canClean = false,
  bool canSubscribe = false,
  bool smart = false,
}) {
  final l10n = context.l10n;
  final rows = [
    if (canPlay) ...[
      (PlaylistAction.play, Icons.play_arrow_rounded, l10n.playlistPlayAll),
      (PlaylistAction.shuffle, Icons.shuffle_rounded, l10n.shuffle),
      (PlaylistAction.enqueue, Icons.playlist_add_rounded, l10n.addToQueue),
    ],
    if (inPage) ...[
      if (canAdd)
        (PlaylistAction.add, Icons.add_rounded, l10n.playlistAddSongs),
      if (canSelect)
        (
          PlaylistAction.select,
          Icons.checklist_rounded,
          l10n.playlistSelectSongs,
        ),
      if (canOrder)
        (PlaylistAction.order, Icons.swap_vert_rounded, l10n.playlistOrder),
    ],
    if (canClean)
      (PlaylistAction.care, Icons.cleaning_services_outlined, l10n.libraryCare),
    if (canSubscribe)
      (PlaylistAction.subscriptions, Icons.sync_rounded, l10n.playlistSubscriptions),
    if (smart)
      (PlaylistAction.rules, Icons.tune_rounded, l10n.playlistEditRules),
    if (canRename)
      (PlaylistAction.rename, Icons.mode_edit_outline_outlined, l10n.rename),
    (
      PlaylistAction.delete,
      Icons.delete_outline_rounded,
      l10n.libraryDeletePlaylist,
    ),
  ];
  // 低频操作收在「更多操作」里，抽屉默认只有日常几项。
  final more = [
    if (pinnedToHome != null)
      (
        PlaylistAction.pinHome,
        Icons.push_pin_outlined,
        pinnedToHome ? l10n.playlistUnpinHome : l10n.playlistPinHome,
      ),
    if (canOrganize)
      (
        PlaylistAction.folder,
        Icons.drive_file_move_outline,
        l10n.playlistSetFolder,
      ),
    if (canChangeCover)
      (PlaylistAction.cover, Icons.image_outlined, l10n.playlistChangeCover),
    if (canExport)
      (
        PlaylistAction.export,
        Icons.file_upload_outlined,
        l10n.playlistExportFile,
      ),
    if (canShare)
      (PlaylistAction.share, Icons.ios_share_rounded, l10n.playlistShare),
    if (canCopy)
      (
        PlaylistAction.copy,
        Icons.content_copy_rounded,
        smart ? l10n.playlistSmartCopy : l10n.playlistCopy,
      ),
    if (canManageMissing)
      (
        PlaylistAction.missing,
        Icons.link_off_rounded,
        l10n.playlistMissingTracks,
      ),
    if (canPin)
      (
        PlaylistAction.shortcut,
        Icons.add_to_home_screen_rounded,
        l10n.pinPlaybackShortcut,
      ),
    if (canWriteNfc) (PlaylistAction.nfc, Icons.nfc_rounded, l10n.nfcWrite),
  ];
  // 只有一两项低频操作时直接列出，不必多点一下。
  final folded = more.length > 2;
  return showActionSheet(
    context,
    title: title,
    leading: cover,
    note: detail,
    rows: folded ? rows : [...rows.take(rows.length - 1), ...more, rows.last],
    more: folded ? more : const [],
    moreLabel: folded ? l10n.moreActions : null,
    destructive: const {PlaylistAction.delete},
  );
}

/// 删除歌单前的确认抽屉，头部是封面和「删除「名称」？」。确认删除时返回 true。
Future<bool> confirmPlaylistDelete(
  BuildContext context, {
  required String name,
  Widget? cover,
}) async {
  final confirmed = await showEchoSheet<bool>(
    context,
    builder: (context) {
      final l10n = context.l10n;
      return SheetFrame(
        title: l10n.playlistDeleteNamed(name),
        note: l10n.libraryDeletePlaylistDetail,
        leading: cover,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SheetButton(
                  label: l10n.cancel,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 8),
                SheetButton(
                  label: l10n.libraryDeletePlaylist,
                  danger: true,
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
  return confirmed ?? false;
}
