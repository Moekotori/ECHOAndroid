import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_hyperlane.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_art.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_backdrop.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_caption.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_look.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_stage.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/player/hyperlane_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _song = {
  'trackId': 'sample',
  'title': 'Current track',
  'artist': 'Artist',
  'queueRevision': 5,
  'queueIndex': 0,
  'playing': false,
  'buffering': false,
  'positionMs': 3000,
  'durationMs': 180000,
  'speed': 1.0,
  'hasNext': true,
  'hasPrevious': false,
  'exclusive': false,
  'output': 'system',
};

void main() {
  late PlayerController player;
  late PlayerOptions options;
  late SettingsController settings;
  late ValueNotifier<bool> local;
  late DuoSession session;
  late List<String> commands;

  Future<void> mount(
    WidgetTester tester, {
    required Future<List<LyricLine>> Function(String) load,
    Map<String, Object> prefs = const {},
    Size size = const Size(833, 468),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = tester.binding.defaultBinaryMessenger;
    const events = EventChannel('app.echo.platform/playback/state');
    const methods = MethodChannel('app.echo.platform/playback');
    const spectrum = EventChannel('app.echo.platform/playback/dsp-spectrum');
    commands = [];
    local = ValueNotifier(true);
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) => listener.success(_song),
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 5,
          'items': [
            {'id': 'sample', 'title': 'Current track', 'durationMs': 180000},
          ],
        };
      }
      commands.add(call.method);
      return null;
    });
    // LiveCatbotSignal 走这条通道；测试里只挂空流，让它安静退化成无频谱。
    messenger.setMockStreamHandler(
      spectrum,
      MockStreamHandler.inline(onListen: (_, listener) {}),
    );
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final type = (raw as Map)['type'] as String;
      if (type == 'status') return {'available': true};
      commands.add(type);
      return true;
    });
    player = PlayerController(playback: LocalPlayback.device!);
    session = DuoSession(
      player: player,
      playback: LocalPlayback.device!,
      output: local,
      isLocal: () => local.value,
      onDisplay: (_) {},
      onFailure: () => fail('Duo startup failed'),
      outputInfo: () => null,
      signalPath: () => null,
      l10n: () => null,
    );
    options = PlayerOptions(
      player: player,
      targets: const [CastTarget.local],
      duo: session,
    );
    settings = SettingsController();
    if (prefs.isNotEmpty) settings.setAll(prefs);
    addTearDown(() {
      DuoUpperLink.instance.reset();
      session.dispose();
      local.dispose();
      options.dispose();
      player.dispose();
      settings.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockStreamHandler(spectrum, null);
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pump();
    await tester.pumpWidget(
      SettingsScope(
        settings: settings,
        child: PlayerScope(
          player: player,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationDelegates,
            home: RepaintBoundary(
              child: PlayerPage(
                displayOnly: true,
                config: PlayerPageConfig(
                  options: options,
                  onOpenLink: () {},
                  lyrics: (track) => load(track.id),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
  }

  const timedLines = [
    LyricLine(Duration.zero, 'Line one'),
    LyricLine(Duration(seconds: 9), 'Line two'),
    LyricLine(Duration(seconds: 14), 'Line three'),
  ];

  const looks = [
    (HyperlaneLook.hyperlaneSp, 'hyperlaneSp'),
    (HyperlaneLook.starflow, 'starflow'),
    (HyperlaneLook.prismFlip, 'prismFlip'),
    (HyperlaneLook.mirrorPulse, 'mirrorPulse'),
  ];

  void expectNoControls() {
    for (final type in [
      HyperlanePlayer,
      HyperlaneStage,
      HyperlaneCaption,
      IconButton,
      TextButton,
      Switch,
      TextField,
      Slider,
      Checkbox,
    ]) {
      expect(find.byType(type), findsNothing, reason: '$type');
    }
  }

  testWidgets(
    'the four hyperlane looks project cover, full lyrics and spectrum',
    (tester) async {
      await mount(
        tester,
        prefs: {'lyricsStyle': looks.first.$2},
        load: (_) async => timedLines,
      );
      for (final (look, name) in looks) {
        settings.setAll({'lyricsStyle': name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(DuoHyperlaneSkin), findsOneWidget, reason: name);
        expect(
          tester.widget<DuoHyperlaneSkin>(find.byType(DuoHyperlaneSkin)).look,
          look,
          reason: name,
        );
        expect(find.byType(HyperlaneBackdrop), findsOneWidget, reason: name);
        expect(find.byType(HyperlaneArt), findsOneWidget, reason: name);
        expect(find.byType(LyricsView), findsOneWidget, reason: name);
        // 有时间轴歌词：不是静态列表，下屏不亮翻页。
        expect(DuoUpperLink.instance.staticLyrics, isFalse, reason: name);
        expectNoControls();
        expect(tester.takeException(), isNull, reason: name);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      DuoUpperLink.instance.reset();
    },
  );

  testWidgets('static lyrics scroll about one screen per lower-screen page', (
    tester,
  ) async {
    await mount(
      tester,
      prefs: {'lyricsStyle': 'starflow'},
      load: (_) async => [
        for (var i = 0; i < 14; i++) LyricLine(LyricLine.untimed, 'Line $i'),
      ],
    );
    expect(DuoUpperLink.instance.staticLyrics, isTrue);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(LyricsView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.pixels, 0, reason: 'first frame sits at the top');
    DuoUpperLink.instance.page(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(
      scrollable.position.pixels,
      greaterThan(0),
      reason: 'the list scrolled after one page',
    );
    expectNoControls();
    expect(commands, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    DuoUpperLink.instance.reset();
  });

  testWidgets(
    'all looks fill a 1920x1080 screen without overflow',
    (tester) async {
      await mount(
        tester,
        prefs: {'lyricsStyle': 'hyperlaneSp'},
        load: (_) async => timedLines,
        size: const Size(1920, 1080),
      );
      for (final (look, name) in looks) {
        settings.setAll({'lyricsStyle': name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(DuoHyperlaneSkin), findsOneWidget, reason: name);
        expect(
          tester.widget<DuoHyperlaneSkin>(find.byType(DuoHyperlaneSkin)).look,
          look,
          reason: name,
        );
        expect(find.byType(LyricsView), findsOneWidget, reason: name);
        expect(find.byType(HyperlaneArt), findsOneWidget, reason: name);
        expect(tester.takeException(), isNull, reason: name);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      DuoUpperLink.instance.reset();
    },
  );
}
