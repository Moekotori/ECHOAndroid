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
      remote.connectedDevice?.canControlPlayback != true) {
    throw const LinkException('No computer is connected');
  }
  try {
    await session.transfers.uploadTrack(id);
  } on LinkException catch (error) {
    if (context.mounted && identical(session, remote.companion)) {
      final l10n = context.l10n;
      showEchoToast(
        context,
        error.code == 'song_transfer_declined'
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
  if (publication == null ||
      expectedSession != null && !identical(session, expectedSession) ||
      remote.connectedDevice?.canControlPlayback != true) {
    throw const LinkException('No computer is connected');
  }
  if (publication.state == PhoneLibraryState.inactive ||
      publication.state == PhoneLibraryState.failed) {
    final l10n = context.l10n;
    final consent = await showEchoDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.linkSharePhone),
        content: Text(
          '${l10n.linkSharePhoneDetail}\n\n'
          '${l10n.linkSignalToDevice(session!.currentDevice!.name)}',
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
    if (consent != true ||
        !context.mounted ||
        !identical(session, remote.companion) ||
        isCurrent?.call() == false) {
      return false;
    }
    await publication.start(
      name: SettingsScope.read(context).text('deviceName'),
    );
  }
  if (!context.mounted ||
      !identical(session, remote.companion) ||
      isCurrent?.call() == false) {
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
    if (!context.mounted ||
        !identical(session, remote.companion) ||
        isCurrent?.call() == false) {
      throw const LinkException(
        'The cast selection changed',
        code: 'queueChanged',
      );
    }
    return currentPositionMs?.call() ?? positionMs;
  }

  if (queue == null) {
    await publication.play(id, positionBeforeSend: positionBeforeSend);
  } else {
    await publication.replaceQueue(
      queue,
      startIndex: startIndex,
      positionBeforeSend: positionBeforeSend,
    );
  }
  if (!identical(session, remote.companion)) return false;
  remote.refresh();
  return true;
}
