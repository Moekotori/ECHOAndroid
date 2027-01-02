import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/share_card.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/ios_library_model.dart';
import '../player/player_sheet.dart';
import 'ios_local_lyrics.dart';
import 'lyric_line.dart';
import 'lyrics_export.dart';
import 'lyrics_export_dialog.dart';
import 'lyrics_offset.dart';

Future<bool> chooseIosLyrics(
  BuildContext context,
  IosAudioFiles files,
  String id, {
  required bool cue,
}) async {
  var whole = false;
  if (cue) {
    final l = context.l10n;
    final choice = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l.lyricsCueTimeline),
        children: [
          for (final disc in [false, true])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, disc),
              child: Text(disc ? l.lyricsCueDisc : l.lyricsCueTrack),
            ),
        ],
      ),
    );
    if (choice == null || !context.mounted) return false;
    whole = choice;
  }
  return files.importLyrics(id, whole: whole);
}

Future<bool> manageIosLyrics(
  BuildContext context, {
  required IosLibraryModel library,
  required String trackId,
  required String title,
  required String artist,
  required List<LyricLine> current,
  required Duration? Function() position,
  required Duration displayDelay,
  required Listenable? trackChanges,
}) async {
  final l = context.l10n;
  final files = library.files;
  final offset = TrackLyricsOffset(trackId);
  try {
    final docs = IosLocalLyrics(await files.lyricsDocuments(trackId));
    offset.load(docs.offsetMs);
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
    return false;
  }
  if (!context.mounted || position() == null) return false;
  final lines = current.where((line) => line.text.trim().isNotEmpty).toList();
  var busy = false;
  final edited = await showPlayerSheet<bool>(
    context,
    title: l.manageTrackLyrics,
    subtitle: title,
    builder: (sheet) => ListenableBuilder(
      listenable: trackChanges ?? library,
      builder: (_, _) => StatefulBuilder(
        builder: (inner, update) {
          final changed = position() == null;
          final disabled = changed || busy;
          Future<void> run(Future<bool> Function() action) async {
            if (busy || position() == null) return;
            update(() => busy = true);
            try {
              final done = await action();
              if (done && sheet.mounted) Navigator.pop(sheet, true);
            } on Exception {
              if (sheet.mounted) showEchoToast(sheet, l.libraryActionFailed);
            } finally {
              if (inner.mounted) update(() => busy = false);
            }
          }

          return PopScope(
            canPop: !busy,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LyricsOffsetControls(
                    offset: offset,
                    lines: current,
                    position: position,
                    delay: displayDelay,
                    enabled: !disabled,
                    trackChanged: changed,
                    onChanged: (next) {
                      if (position() == null || busy) return;
                      update(
                        () => offset.adjust(next, () {
                          if (inner.mounted) update(() {});
                        }),
                      );
                    },
                    onRetry: () => run(() async {
                      await offset.flush();
                      return false;
                    }),
                  ),
                  ListTile(
                    title: Text(l.tagLyricsImport),
                    onTap: disabled
                        ? null
                        : () => run(
                            () => chooseIosLyrics(
                              sheet,
                              files,
                              trackId,
                              cue: library.index.cueTracks.contains(trackId),
                            ),
                          ),
                  ),
                  if (library.index.withSelectedLyrics.contains(trackId))
                    ListTile(
                      title: Text(l.restoreAutomaticLyrics),
                      onTap: disabled
                          ? null
                          : () => run(() async {
                              await files.clearLyricsSelection(trackId);
                              return true;
                            }),
                    ),
                  if (lines.isNotEmpty) ...[
                    ListTile(
                      title: Text(l.lyricsExportTitle),
                      onTap: disabled
                          ? null
                          : () => run(
                              () => showLyricsExport(
                                sheet,
                                id: trackId,
                                title: title,
                                document: LyricsExport(
                                  current,
                                  delta: offset.delta,
                                ),
                              ),
                            ),
                    ),
                    ListTile(
                      title: Text(l.shareLyricsCard),
                      onTap: disabled
                          ? null
                          : () => run(() async {
                              final now =
                                  position()! -
                                  displayDelay -
                                  Duration(milliseconds: offset.delta);
                              final line = lines.lastWhere(
                                (it) => !it.at.isNegative && it.at <= now,
                                orElse: () => lines.first,
                              );
                              await shareEchoCard(
                                sheet,
                                heading: 'ECHO',
                                body: line.text,
                                footer: [
                                  title,
                                  artist,
                                ].where((t) => t.isNotEmpty).join(' · '),
                              );
                              return false;
                            }),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
  if (!await offset.flush(close: true) && context.mounted) {
    showEchoToast(context, l.lyricsOffsetFailed);
  }
  return edited == true || offset.changed;
}
