import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../l10n/localization.dart';
import 'player_controller.dart';

IconData playModeIcon(PlayMode mode) => switch (mode) {
  PlayMode.sequential => Icons.arrow_right_alt_rounded,
  PlayMode.shuffle => Icons.shuffle_rounded,
  PlayMode.loopOne => Icons.repeat_one_rounded,
  PlayMode.loopAll => Icons.repeat_rounded,
  PlayMode.smartRadio => Icons.sensors_rounded,
};

Future<void> showPlayModeSheet(
  BuildContext context,
  PlayerController player,
) async {
  final l10n = context.l10n;
  final current = player.playMode;
  final selected = await showActionSheet<PlayMode>(
    context,
    title: l10n.playModeSemantics(current.localizedLabel(l10n)),
    rows: [
      for (final mode in PlayMode.values)
        if (mode != PlayMode.smartRadio || player.supportsSmartRadio)
          (
            mode,
            mode == current ? Icons.check_rounded : playModeIcon(mode),
            mode.localizedLabel(l10n),
          ),
    ],
  );
  if (context.mounted && selected != null) player.playMode = selected;
}
