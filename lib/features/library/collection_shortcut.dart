import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';

Future<void> pinCollectionPlayback(
  BuildContext context,
  LocalCollectionParent kind,
  String id,
  String label,
) async {
  var accepted = false;
  try {
    accepted = await const LocalCollections().pinPlayback(kind.name, id, label);
  } on Exception {
    // Some launchers do not support pinned shortcuts.
  }
  if (!accepted && context.mounted) {
    showEchoToast(context, context.l10n.playbackShortcutUnavailable);
  }
}
