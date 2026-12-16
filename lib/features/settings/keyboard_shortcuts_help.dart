import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../l10n/localization.dart';

Future<void> showKeyboardShortcutsHelp(BuildContext context) async {
  final l10n = context.l10n;
  await showEchoDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.keyboardShortcutsHelp),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (keys, label) in [
            ('Ctrl + 1–4', l10n.keyboardSwitchTabs),
            ('Ctrl + ,', l10n.settings),
            ('Ctrl + F', l10n.search),
            ('Ctrl + Space', l10n.keyboardPlayPause),
            ('Ctrl + ← / →', '${l10n.previousTrack} / ${l10n.nextTrack}'),
            ('Ctrl + Shift + ← / →', l10n.keyboardSeek),
            ('Ctrl + /', l10n.keyboardShortcutsHelp),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(keys, style: Theme.of(dialog).textTheme.labelLarge),
                  Text(label),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text(l10n.done),
        ),
      ],
    ),
  );
}
