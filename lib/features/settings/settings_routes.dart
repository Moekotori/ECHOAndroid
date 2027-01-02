import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../balance/balance_page.dart';
import '../connect/connected_device.dart';
import '../equalizer/equalizer_page.dart';
import '../headphone/headphone_correction_page.dart';
import '../licenses/licenses_page.dart';
import '../lyrics/jizura/jizura_settings_page.dart';
import '../lyrics/lyrics_style_page.dart';
import '../lyrics/ai_lyrics_page.dart';
import '../lyrics/word_highlight_page.dart';
import '../plugins/plugin_appearance_page.dart';
import '../plugins/plugins_page.dart';
import '../../preview/sample_diagnostic_capture.dart';
import '../sound_presets/sound_presets_page.dart';
import 'diagnostic_logs_page.dart';
import 'lastfm_settings_page.dart';
import 'settings_catalog.dart';
import 'settings_detail_page.dart';
import 'settings_nav.dart';
import 'theme_gallery_page.dart';

/// 设置子页面 ID 对应的页面。设置标签和首页侧边菜单共用。
Widget buildSettingsPage(
  BuildContext context,
  String pageId, {
  String? rowId,
  VoidCallback? onBack,
}) {
  final id = settingPageAvailable(pageId) ? pageId : 'sound';
  return switch (id) {
    'plugins' => PluginsPage(onBack: onBack),
    'eq' => const EqualizerPage(),
    'lastfm' => const LastFmSettingsPage(),
    'headphoneEq' => const HeadphoneCorrectionPage(),
    'soundPresets' => const SoundPresetsPage(),
    'balance' => const BalancePage(),
    'pluginAppearance' => const PluginAppearancePage(),
    'themeGallery' => const ThemeGalleryPage(),
    'lyricsStyle' => const LyricsStylePage(),
    'wordHighlight' => const WordHighlightPage(),
    'jizura' => const JizuraSettingsPage(),
    'aiLyrics' => const AiLyricsPage(),
    'pluginLyricsAppearance' => const PluginAppearancePage(lyricsOnly: true),
    'licenses' => LicensesPage(
      android:
          AppUpdates.isAndroid || const bool.fromEnvironment('ECHO_PREVIEW'),
    ),
    'diagnostics' => DiagnosticLogsPage(
      capture: const bool.fromEnvironment('ECHO_PREVIEW')
          ? sampleDiagnosticCapture
          : const DiagnosticCapture(),
    ),
    _ => SettingsDetailPage(
      page: settingPage(
        context.l10n,
        id,
        deviceName: ConnectedDevice.of(context).name,
      ),
      highlight: rowId,
    ),
  };
}

/// 在 [navigator] 里推入一张设置子页面；页面里的下一级入口继续推在同一个栈里。
/// [rowId] 指定时滚到并高亮那一行（搜索结果用）。
void pushSettingsPage(
  NavigatorState navigator,
  String pageId, {
  String? rowId,
}) {
  navigator.push(settingsPageRoute(pageId, rowId: rowId));
}

bool canRestoreSettingsPage(BuildContext context, String id) =>
    settingPageAvailable(id) &&
    switch (id) {
      'pluginAppearance' ||
      'themeGallery' ||
      'lyricsStyle' ||
      'wordHighlight' ||
      'jizura' ||
      'aiLyrics' ||
      'pluginLyricsAppearance' ||
      'licenses' ||
      'diagnostics' => true,
      _ => settingsCatalog(
        context.l10n,
        deviceName: ConnectedDevice.of(context).name,
      ).containsKey(id),
    };

Route<void> settingsPageRoute(String pageId, {String? rowId}) =>
    CupertinoPageRoute<void>(
      settings: RouteSettings(name: 'memory/settings', arguments: pageId),
      builder: (context) {
        final navigator = Navigator.of(context);
        return SettingsNav(
          open: (id, {rowId}) => pushSettingsPage(navigator, id, rowId: rowId),
          child: buildSettingsPage(
            context,
            pageId,
            rowId: rowId,
            onBack: navigator.maybePop,
          ),
        );
      },
    );
