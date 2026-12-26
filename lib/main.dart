import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app/echo_app.dart';
import 'app/frame_profile.dart';
import 'design/grain.dart';
import 'design/page_memory.dart';
import 'features/backdrop/background_files.dart';
import 'features/duo/duo_console.dart';
import 'features/duo/input_probe_page.dart';
import 'features/settings/settings_controller.dart';
import 'features/settings/settings_store.dart';
import 'preview/pc_preview_songs.dart';

// Keep the secondary entrypoint in the main library for debug/JIT builds.
@pragma('vm:entry-point')
void lowerDeck() {
  if (kDebugMode) runApp(const InputProbePage());
}

@pragma('vm:entry-point')
void duoConsole() => runApp(const DuoConsole());

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kProfileMode && const bool.fromEnvironment('ECHO_FRAME_PROFILE')) {
    startFrameProfile();
  }
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  const preview = bool.fromEnvironment('ECHO_PREVIEW');
  final migrateAndroid =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android && !preview;
  // 首帧仍用存档里的外观和页面，各存储独立读取。
  final (settings, pages, plugins, backgrounds) = await (
    FileSettingsStore.open().then(
      (store) => SettingsController.load(
        store,
        readLegacyMseb: migrateAndroid ? readLegacyMsebSettings : null,
        readLegacyAudio: migrateAndroid
            ? const AndroidAudioSettings().readLegacy
            : null,
        readLegacyFolderWatch: migrateAndroid
            ? const LocalLibraryWatch().readLegacyEnabled
            : null,
      ),
    ),
    preview
        ? Future.value(PageMemory())
        : FileSettingsStore.open(fileName: 'pages.json').then(PageMemory.load),
    FileSettingsStore.open(fileName: 'plugins.settings.json'),
    DirectoryBackgroundFiles.open(),
  ).wait;
  // 网页样例带上从 PC 曲库导出的真实曲目和歌词，见 tool/export_preview_songs.py。
  if (preview) {
    await PcPreviewSongs.load();
    if (const String.fromEnvironment('ECHO_PAGE') == 'bands') {
      pages.write('active-tab', 1);
      pages.write('catalog/view', 6);
    }
  }
  final legacyScanDuration = switch (settings.text('minDuration')) {
    '不忽略' when migrateAndroid => 0,
    '60 秒' when migrateAndroid => 60000,
    _ => null,
  };
  WidgetsBinding.instance.addPostFrameCallback((_) => Grain.ensure());
  runApp(
    EchoApp(
      settings: settings,
      launchIntro: true,
      pageMemory: pages,
      pluginStore: plugins,
      backgroundFiles: backgrounds,
      legacyScanDuration: legacyScanDuration,
    ),
  );
}
