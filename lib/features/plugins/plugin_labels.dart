import '../../l10n/localization.dart';

String pluginPermissionLabel(AppLocalizations l, String permission) =>
    switch (permission) {
      'playback.read' => l.pluginReadPlayback,
      'playback.control' => l.pluginControlPlayback,
      'library.search' => l.pluginSearchLibrary,
      'network' => l.pluginNetwork,
      'storage' => l.pluginStorage,
      'ui.page' => l.pluginUiPage,
      'ui.home' => l.pluginUiHome,
      'ui.player' => l.pluginUiPlayer,
      'ui.theme' => l.pluginUiTheme,
      'ui.lyrics' => l.pluginUiLyrics,
      'lyrics.provider' => l.pluginLyricsProvider,
      'source.provider' => l.pluginSourcePermission,
      _ => permission,
    };

String pluginSlotLabel(AppLocalizations l, String slot) => switch (slot) {
  'home' => l.pluginHomeSlot,
  'player' => l.pluginPlayerSlot,
  _ => l.pluginPageSlot,
};
