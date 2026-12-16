import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../settings/settings_controller.dart';

int _loadedFonts = 0;

Future<String> _registerFont(Uint8List bytes) async {
  final family = 'EchoImportedLyrics${++_loadedFonts}';
  await (FontLoader(
    family,
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  return family;
}

Future<String?> loadLyricsFont() async {
  try {
    final bytes = await const LocalLyricsFont().load();
    return bytes == null ? null : await _registerFont(bytes);
  } on Exception {
    return null;
  }
}

Future<void> changeLyricsFont(BuildContext context) async {
  const font = LocalLyricsFont();
  final settings = SettingsScope.read(context);
  try {
    var reset = false;
    if (settings.importedLyricsFont != null) {
      final l10n = context.l10n;
      final choice = await showEchoDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(l10n.lyricsFont),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(l10n.reset),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(l10n.lyricsFontImport),
            ),
          ],
        ),
      );
      if (choice == null || !context.mounted) return;
      reset = choice;
    }
    String? family;
    if (reset) {
      await font.reset();
    } else {
      final bytes = await font.pick();
      if (bytes == null) return;
      family = await _registerFont(bytes);
    }
    if (context.mounted) settings.setImportedLyricsFont(family);
  } on Exception {
    if (context.mounted) showEchoToast(context, context.l10n.lyricsFontFailed);
  }
}

TextStyle lyricsFontStyle(BuildContext context, TextStyle style) {
  final family = SettingsScope.maybeOf(context)?.importedLyricsFont;
  if (family == null) return style;
  return style.copyWith(
    fontFamily: family,
    fontFamilyFallback: [
      ?style.fontFamily,
      ...?style.fontFamilyFallback,
      'EchoUiSC',
    ],
  );
}
