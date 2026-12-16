import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'equalizer_presets.dart';

Future<void> analyzeReplayGain(BuildContext context) async {
  final player = PlayerScope.read(context);
  final track = player.track;
  final l10n = context.l10n;
  if (track == null || !player.isNative) {
    showEchoToast(context, l10n.replayGainLocalOnly);
    return;
  }
  try {
    final gain = await const LocalLibraryFiles().analyzeTrackReplayGain(
      track.id,
    );
    if (context.mounted) {
      showEchoToast(
        context,
        l10n.replayGainSaved(track.title, formatGain(gain)),
      );
    }
  } on PlatformException catch (error) {
    if (!context.mounted) return;
    showEchoToast(context, switch (error.code) {
      'replayGainNotLocal' => l10n.replayGainLocalOnly,
      'replayGainDecodeFailed' => l10n.replayGainDecodeFailed,
      'replayGainBusy' || 'scanBusy' || 'requestBusy' => l10n.replayGainBusy,
      'unsupportedFormat' => l10n.replayGainUnsupported,
      'tagSourceChanged' => l10n.tagSourceChanged,
      'tagRecoveryRequired' => l10n.tagRecoveryRequired,
      'permissionDenied' ||
      'permissionUnavailable' => l10n.replayGainPermission,
      _ => l10n.replayGainWriteFailed,
    });
  }
}
