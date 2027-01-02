import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_catbot.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_deck.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_frame.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_instruments.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_orbit.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_page.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/styles/catbot_style.dart';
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

  testWidgets('catbot skin shows the orbit stage with no operable controls', (
    tester,
  ) async {
    await mount(tester, prefs: {'lyricsStyle': CatbotLyrics.id},
        load: (_) async => timedLines);
    expect(find.byType(DuoCatbotSkin), findsOneWidget);
    expect(find.byType(CatbotOrbit), findsOneWidget);
    expect(find.byType(CatbotSpectrum), findsOneWidget);
    expect(find.byType(CatbotDeck), findsOneWidget);
    final deck = tester.widget<CatbotDeck>(find.byType(CatbotDeck));
    expect(deck.frame, isA<CatbotFrame>());
    expect(deck.loading, isFalse);
    // 上屏带时间轴歌词：不是静态行模式，下屏不亮翻页。
    expect(DuoUpperLink.instance.staticLyrics, isFalse);
    // 作者页的控件与可拖波形都不允许出现，常见控件类一并检查。
    for (final type in [
      CatbotLyricsPage,
      CatbotWaveform,
      IconButton,
      TextButton,
      Switch,
      TextField,
      Slider,
      Checkbox,
    ]) {
      expect(find.byType(type), findsNothing, reason: '$type');
    }
    // 画面焊死：点按与拖动不产生任何命令，播放状态不变。
    await tester.tapAt(const Offset(610, 250));
    await tester.dragFrom(const Offset(400, 200), const Offset(0, 120));
    await tester.pump();
    expect(commands, isEmpty);
    expect(player.playing, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    DuoUpperLink.instance.reset();
  });

  testWidgets('static lyrics advance by two lines per lower-screen page', (
    tester,
  ) async {
    const staticLines = [
      LyricLine(LyricLine.untimed, 'One'),
      LyricLine(LyricLine.untimed, 'Two'),
      LyricLine(LyricLine.untimed, 'Three'),
      LyricLine(LyricLine.untimed, 'Four'),
    ];
    await mount(tester, prefs: {'lyricsStyle': CatbotLyrics.id},
        load: (_) async => staticLines);
    expect(DuoUpperLink.instance.staticLyrics, isTrue);
    int line() =>
        tester.widget<CatbotDeck>(find.byType(CatbotDeck)).clock.value;
    expect(line(), 0);
    DuoUpperLink.instance.page(1);
    await tester.pump();
    expect(line(), 2, reason: 'one page advances two lines');
    DuoUpperLink.instance.page(-1);
    await tester.pump();
    expect(line(), 0, reason: 'paging back returns to the first line');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    DuoUpperLink.instance.reset();
  });

  testWidgets('catbot skin fills a 1920x1080 screen without overflow', (
    tester,
  ) async {
    await mount(
      tester,
      prefs: {'lyricsStyle': CatbotLyrics.id},
      load: (_) async => timedLines,
      size: const Size(1920, 1080),
    );
    expect(find.byType(DuoCatbotSkin), findsOneWidget);
    expect(find.byType(CatbotOrbit), findsOneWidget);
    expect(find.byType(CatbotDeck), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    DuoUpperLink.instance.reset();
  });
}
