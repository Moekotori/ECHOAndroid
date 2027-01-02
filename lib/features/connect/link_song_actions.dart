import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';
import 'link_collection_download.dart';
import 'remote_controller.dart';
import '../../design/echo_dialog.dart';

Future<void> refreshAfterLinkDownload(LocalMusicLibrary library) async {
  try {
    await indexCollectionDownloads(library, waitForCompletion: false);
  } on Exception {
    // A successful transfer is already published even if the library refresh fails.
  }
}

Future<bool> sendLocalTrack(
  BuildContext context,
  RemoteController remote,
  String id, {
  CompanionSession? expectedSession,
}) async {
  final session = remote.companion;
  if (session == null ||
      expectedSession != null && !identical(session, expectedSession) ||
      remote.connectedDevice?.canTransferSongs != true) {
    throw const LinkException('No computer is connected');
  }
  try {
    await session.transfers.uploadTrack(id);
  } on Exception catch (error) {
    if (context.mounted && identical(session, remote.companion)) {
      final l10n = context.l10n;
      showEchoToast(
        context,
        error is LinkException && error.code == 'song_transfer_declined'
            ? l10n.linkTransferDeclined
            : l10n.linkTransferNotConfirmed,
      );
    }
    return false;
  }
  if (context.mounted && identical(session, remote.companion)) {
    showEchoToast(context, context.l10n.linkTransferSent);
  }
  return true;
}

Future<String?> pickIosLinkTrack(
  BuildContext context,
  IosAudioFiles audio,
  String title,
  bool Function() current,
) async {
  final catalog = await audio.catalog();
  if (!context.mounted || !current()) return null;
  final tracks = (catalog['tracks'] as List? ?? const [])
      .whereType<Map>()
      .where((t) => t['available'] != false && t['id'] is String)
      .toList();
  return showEchoDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(title),
      content: tracks.isEmpty
          ? Text(dialog.l10n.iosNoAudioFiles)
          : SizedBox(
              width: 360,
              height: 400,
              child: ListView.builder(
                itemCount: tracks.length,
                itemBuilder: (_, index) {
                  final track = tracks[index];
                  return ListTile(
                    title: Text(
                      track['title'] as String? ?? track['id'] as String,
                    ),
                    onTap: () => Navigator.pop(dialog, track['id'] as String),
                  );
                },
              ),
            ),
    ),
  );
}

Future<bool> castLocalTrack(
  BuildContext context,
  RemoteController remote,
  String id, {
  int positionMs = 0,
  int Function()? currentPositionMs,
  List<String>? queue,
  int startIndex = 0,
  CompanionSession? expectedSession,
  bool Function()? isCurrent,
}) async {
  final session = remote.companion;
  final publication = session?.phoneLibrary;
  final target = remote.outputSelection;
  bool current() =>
      context.mounted &&
      identical(session, remote.companion) &&
      target == remote.outputSelection &&
      isCurrent?.call() != false;
  if (session == null ||
      publication == null ||
      expectedSession != null && !identical(session, expectedSession) ||
      remote.connectedDevice?.canControlPlayback != true) {
    throw const LinkException('No computer is connected');
  }
  if (!current()) return false;
  if (publication.state == PhoneLibraryState.inactive ||
      publication.state == PhoneLibraryState.failed) {
    final l10n = context.l10n;
    final consent = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.linkSharePhone),
        content: Text(
          '${l10n.linkSharePhoneDetail}\n\n'
          '${l10n.linkSignalToDevice(session.currentDevice!.name)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.shareAndCast),
          ),
        ],
      ),
    );
    if (consent != true || !context.mounted || !current()) {
      return false;
    }
    await publication.start(
      name: SettingsScope.read(context).text('deviceName'),
    );
  }
  if (!context.mounted || !current()) {
    return false;
  }
  if (publication.state != PhoneLibraryState.sharing) {
    final l10n = context.l10n;
    showEchoToast(
      context,
      publication.state == PhoneLibraryState.needsAddress
          ? l10n.linkShareAddressNeeded
          : l10n.linkShareAddressChecking,
    );
    return false;
  }
  int positionBeforeSend() {
    if (!current()) {
      throw const LinkException(
        'The cast selection changed',
        code: 'queueChanged',
      );
    }
    return currentPositionMs?.call() ?? positionMs;
  }

  final before = session.currentPlayback;
  var result = queue == null
      ? await publication.play(id, positionBeforeSend: positionBeforeSend)
      : await publication.replaceQueue(
          queue,
          startIndex: startIndex,
          positionBeforeSend: positionBeforeSend,
        );
  final instance = result.playbackId;
  final occurrence = result.currentQueueId;
  if (instance != null && instance == before?.playbackId) {
    throw const LinkException('Cast was not installed', code: 'stale_queue');
  }
  for (var i = 0; i < 16 && result.state == 'loading'; i++) {
    if (!current()) return false;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!current()) return false;
    result = await session.read();
    if (instance != null && result.playbackId != instance ||
        occurrence != null && result.currentQueueId != occurrence) {
      throw const LinkException('Cast selection changed', code: 'stale_queue');
    }
  }
  if (!current()) return false;
  final latest = session.currentPlayback;
  if (latest != null &&
      (latest.playbackId != result.playbackId ||
          latest.currentQueueId != result.currentQueueId ||
          latest.playing != result.playing)) {
    throw const LinkException('Cast selection changed', code: 'stale_queue');
  }
  remote.refresh();
  if (!result.playing) {
    throw const LinkException(
      'PC did not start playing',
      code: 'mobileHandoffNotReady',
    );
  }
  return true;
}
