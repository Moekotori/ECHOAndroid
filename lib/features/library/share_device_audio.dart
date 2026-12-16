import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';

Future<void> shareDeviceAudio(BuildContext context, String trackId) async {
  try {
    await const SystemAudioFiles().shareOriginal(trackId);
  } on Exception {
    if (context.mounted) {
      showEchoToast(context, context.l10n.libraryActionFailed);
    }
  }
}
