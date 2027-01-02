import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'ios_library_model.dart';

/// Opening audio from Files requests a local copy and playback. Only opaque
/// catalog IDs cross the channel, even for a cold start or a cancelled offer.
Future<void> confirmIosAudio(
  GlobalKey<NavigatorState> navigator,
  IosLibraryModel library,
  PlayerController player,
  ({String id, int count}) batch,
) async {
  await WidgetsBinding.instance.endOfFrame;
  final context = navigator.currentContext;
  final files = library.files;
  try {
    if (context == null || !context.mounted) {
      await files.resolveDocuments(batch.id, accept: false);
      return;
    }
    final l = context.l10n;
    final accepted = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.iosOpenAudioConfirm),
        content: Text(l.trackCount(batch.count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.play),
          ),
        ],
      ),
    );
    final before = player.nativeState;
    final output = player.outputSelection?.call();
    final ids = await files.resolveDocuments(
      batch.id,
      accept: accepted == true && context.mounted,
    );
    if (!context.mounted || ids.isEmpty) return;
    var index = library.index;
    if (!ids.every(index.byId.containsKey)) {
      final data = await files.catalog();
      index = IosTrackIndex(
        data['tracks'] as List? ?? const [],
        data['favorites'] as List? ?? const [],
      );
    }
    if (!context.mounted) return;
    final tracks = index.available(index.resolve(ids));
    final now = player.nativeState;
    if (tracks.isEmpty ||
        before.queueRevision != now.queueRevision ||
        before.queueIndex != now.queueIndex ||
        before.trackId != now.trackId ||
        before.playing != now.playing ||
        output != player.outputSelection?.call()) {
      showEchoToast(context, l.iosImportCount(ids.length));
      return;
    }
    player.play(tracks.first, queue: tracks, startIndex: 0);
  } on Exception {
    if (context != null && context.mounted) {
      showEchoToast(context, context.l10n.iosAudioFilesError);
    }
  }
}
