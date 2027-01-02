import 'package:echo_mobile/app/app_shell.dart';
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/eq_bars.dart';
import 'package:echo_mobile/design/motion.dart';
import 'package:echo_mobile/design/spring_chime/art.dart';
import 'package:echo_mobile/design/spring_chime/companion.dart';
import 'package:echo_mobile/design/spring_chime/jacket.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/design/theme_presets.dart';
import 'package:echo_mobile/features/home/device_home_sections.dart';
import 'package:echo_mobile/features/home/home_section.dart';
import 'package:echo_mobile/features/home/spring_banner.dart';
import 'package:echo_mobile/features/home/spring_recent_shelf.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_glyphs.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('春铃随明暗切换，互动不改变播放，恢复默认时移除装饰', (t) async {
    await t.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final settings = SettingsController()..set('theme', '浅色');
    await t.pumpWidget(EchoApp(preview: true, settings: settings));
    final shell = t.element(find.byType(AppShell));
    final player = PlayerScope.read(shell);
    final banner = find.byType(SpringBanner);
    expect(banner, findsNothing);

    Future<void> step() async {
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    settings.set(ThemePreset.key, 'echo.spring-chime');
    await step();
    expect(banner, findsOneWidget);
    expect(EchoColors.of(shell).accent, const Color(0xffb32044));
    final before = (player.track?.id, player.playing);
    await t.tap(banner);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(
      find.byWidgetPredicate(
        (w) => w is SpringArt && w.name == 'peach-replies',
      ),
      findsNWidgets(2),
    );
    expect((player.track?.id, player.playing), before);
    settings.set('theme', '深色');
    await step();
    expect(EchoColors.of(shell).accent, const Color(0xffffa1b5));
    expect(
      find.byWidgetPredicate(
        (w) => w is SpringArt && w.name == 'lantern-replies',
      ),
      findsNWidgets(2),
    );
    settings.set(ThemePreset.key, '');
    await step();
    expect(banner, findsNothing);
    expect(EchoColors.of(shell).springChime, isFalse);
    expect(settings.text('lyricsStyle'), '流光');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('本机新春横排按点选位置播放完整队列，时长跟随显示设置', (t) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(640, 1360);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final messenger = t.binding.defaultBinaryMessenger;
    const home = EventChannel('app.echo.platform/library/home');
    const library = MethodChannel('app.echo.platform/library');
    messenger.setMockStreamHandler(
      home,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    final rows = [
      for (var i = 0; i < 10; i++)
        {
          'id': '$i',
          'title': 'Track $i',
          'artist': 'Artist',
          'durationMs': 180000,
          'clipStartMs': 0,
          'clipEndMs': 0,
        },
    ];
    messenger.setMockMethodCallHandler(
      library,
      (call) async => switch (call.method) {
        'homeFeed' => {'recent': rows},
        'pinnedPlaylists' => [],
        _ => null,
      },
    );
    final settings = SettingsController();
    final player = PlayerController();
    addTearDown(() {
      messenger.setMockStreamHandler(home, null);
      messenger.setMockMethodCallHandler(library, null);
      player.dispose();
      settings.dispose();
    });
    final preset = ThemePreset.byId('echo.spring-chime')!;
    await t.pumpWidget(
      MaterialApp(
        theme: echoTheme(
          Brightness.light,
          palette: preset.colors(Brightness.light),
        ),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScope(
          settings: settings,
          child: PlayerScope(
            player: player,
            child: Scaffold(
              body: DeviceHomeSections(
                library: LocalMusicLibrary.device!,
                openLibrary: () {},
                compose: (sections, status) =>
                    sections[HomeSection.recent] ?? const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(SpringRecentShelf), findsOneWidget);
    expect(find.text('3:00'), findsWidgets);
    await t.tap(find.text('Track 1'));
    await t.pump();
    expect(player.track?.id, '1');
    expect(
      player.sampleQueue.map((track) => track.id),
      rows.map((row) => row['id']),
    );
    settings.set('showTrackDuration', false);
    await t.pump();
    expect(find.text('3:00'), findsNothing);
    expect(find.byType(EqBars), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('减弱动画时点播放条仍会探头，1.3 秒后回到原图', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const MotionPreference(
          calm: true,
          child: Center(
            child: SpringCompanion(
              response: SpringResponse.wave,
              child: SpringArt('singing', width: 44, height: 44),
            ),
          ),
        ),
      ),
    );
    final peek = find.byWidgetPredicate(
      (w) => w is SpringArt && w.name == 'peek',
    );
    expect(peek, findsNothing);
    await t.tap(find.byType(SpringCompanion));
    await t.pump();
    expect(peek, findsOneWidget);
    await t.pump(const Duration(milliseconds: 1300));
    expect(peek, findsNothing);
  });

  testWidgets('宽版春铃分开处理点人物、打开封面及切歌', (t) async {
    final tracks = SampleLibrary().local.take(2).toList();
    final player = PlayerController()..play(tracks.first, queue: tracks);
    addTearDown(player.dispose);
    var opened = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: echoTheme(
          Brightness.dark,
          palette: ThemePreset.byId(
            'echo.spring-chime',
          )!.colors(Brightness.dark),
        ),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PlayerScope(
          player: player,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SpringBanner(onOpenPlayer: () => opened++),
            ),
          ),
        ),
      ),
    );
    final area = t.getRect(
      find.byWidgetPredicate(
        (w) => w is SpringArt && w.name == 'spring-greetings',
      ),
    );
    await t.tapAt(area.topLeft + Offset(area.width * .75, area.height * .45));
    await t.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is SpringArt && w.name == 'lantern-replies',
      ),
      findsNWidgets(2),
    );
    expect(player.track, tracks.first);
    expect(opened, 0);
    await t.tap(find.byType(SpringJacket));
    await t.pump();
    expect(opened, 1);
    await t.tap(
      find.byWidgetPredicate(
        (w) => w is PlayerGlyph && w.kind == PlayerGlyphKind.next,
      ),
    );
    await t.pump();
    expect(player.track, tracks.last);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
