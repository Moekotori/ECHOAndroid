import 'package:echo_mobile/features/lyrics/lyrics_style_page.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/phosphor_controls.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final style in [true, false]) {
    testWidgets('${style ? "歌词样式" : "终端控制栏"}在离屏与后台停表，恢复后继续更新', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1170, 2532);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = SettingsController();
      final player = PlayerController();
      player.play(
        const Track(
          id: 's',
          title: 'Song',
          artist: 'Test',
          album: 'Test',
          duration: Duration(seconds: 240),
          quality: AudioQuality.lossless('FLAC'),
          cover: CoverArt(1),
          indexKey: 'S',
        ),
      );
      final frame = ValueNotifier(0.0);
      final visible = ValueNotifier(true);
      addTearDown(() {
        settings.dispose();
        player.dispose();
        frame.dispose();
        visible.dispose();
      });
      final controls = PhosphorControls(
        player: player,
        frame: frame,
        mode: 'repeat',
        sleep: 0,
        onSeek: (_) {},
        onScrub: () {},
        onMode: () {},
        onModes: () {},
        onQueue: () {},
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScope(
            settings: settings,
            child: PlayerScope(
              player: player,
              child: Scaffold(
                body: ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, on, child) => Offstage(
                    offstage: !on,
                    child: TickerMode(enabled: on, child: child!),
                  ),
                  child: style ? const LyricsStylePage() : controls,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      visible.value = false;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      var builds = 0;
      final old = debugOnRebuildDirtyWidget;
      addTearDown(() => debugOnRebuildDirtyWidget = old);
      debugOnRebuildDirtyWidget = (e, _) => builds++;
      await tester.pump(const Duration(seconds: 8));
      expect(builds, 0);
      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      builds = 0;
      if (!style) {
        // 逐帧时钟仅重绘方格，不重建控件。
        frame.value += .016;
        await tester.pump(const Duration(milliseconds: 16));
        expect(builds, 0);
      }
      await tester.pump(const Duration(milliseconds: 2800));
      expect(builds, greaterThan(0));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      builds = 0;
      await tester.pump(const Duration(seconds: 8));
      expect(builds, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      builds = 0;
      await tester.pump(const Duration(seconds: 3));
      expect(builds, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
