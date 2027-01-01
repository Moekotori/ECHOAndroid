import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_terminal_code.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_blocks.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_cat.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_chrome.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_commands.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_lyrics_list.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_page.dart';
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
  late MockStreamHandlerEventSink sink;
  late ValueNotifier<bool> local;
  late DuoSession session;

  /// 与 duo_display_test 同一套夹具：把只读播放页挂在设置与播放器上，
  /// mock 原生播放事件流、方法通道与 duoBridge。
  Future<void> mount(
    WidgetTester tester, {
    required Future<List<LyricLine>> Function(String) load,
    Map<String, Object> prefs = const {'lyricsStyle': 'Terminal Code'},
    Size size = const Size(833, 468),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = tester.binding.defaultBinaryMessenger;
    const events = EventChannel('app.echo.platform/playback/state');
    const methods = MethodChannel('app.echo.platform/playback');
    local = ValueNotifier(true);
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          listener.success(_song);
        },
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
      return null;
    });
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final type = (raw as Map)['type'] as String;
      if (type == 'status') return {'available': true};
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
      session.dispose();
      local.dispose();
      options.dispose();
      player.dispose();
      settings.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      DuoUpperLink.instance.reset();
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
            home: PlayerPage(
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
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
  }

  ScrollableState mainList(WidgetTester tester) => tester.state<
      ScrollableState>(
    find.descendant(
      of: find.byType(DuoTerminalCodeSkin),
      matching: find.byType(Scrollable),
    ).first,
  );

  testWidgets(
    'terminal skin paints welcome and lyrics read-only and no control appears',
    (tester) async {
      await mount(
        tester,
        load: (_) async => [
          for (var i = 0; i < 8; i++)
            LyricLine(Duration(seconds: i * 7), 'Line ${i + 1}'),
        ],
      );
      // 走的是皮肤拼装，不是作者的整页。
      expect(find.byType(TerminalLyricsPage), findsNothing);
      expect(find.byType(DuoTerminalCodeSkin), findsOneWidget);
      // 左栏欢迎块：观赏猫 + 打字机曲名；右栏歌词块是作者的列表（不浏览不跳转）。
      expect(find.byType(TerminalCat), findsOneWidget);
      expect(find.byType(TerminalTypeText), findsOneWidget);
      expect(find.byType(TerminalBlock), findsAtLeastNWidgets(2));
      expect(find.byType(TerminalLyricsList), findsOneWidget);
      // 作者页的可操作部件全部缺席：顶栏、播放头、键帽、命令面板、
      // 可点块头的欢迎/队列/信号/账单。
      for (final part in [
        TerminalTopBar,
        TerminalPlayhead,
        TerminalKey,
        TerminalPalette,
        TerminalWelcome,
        TerminalUpNext,
        TerminalSignalBlock,
        TerminalCostBlock,
      ]) {
        expect(find.byType(part), findsNothing, reason: '$part');
      }
      for (final control in [
        IconButton,
        TextButton,
        Switch,
        TextField,
        Slider,
        Checkbox,
      ]) {
        expect(find.byType(control), findsNothing, reason: '$control');
      }
      expect(find.byType(TerminalIdleBars), findsNothing);
      expect(tester.takeException(), isNull);

      // 播放中：状态行点亮 LIVE，方块猫跟着节拍。
      sink.success({..._song, 'playing': true});
      await tester.pump();
      await tester.pump();
      expect(find.text('LIVE'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'plain lyrics stay in the own plain list and it scrolls one page per flip',
    (tester) async {
      await mount(
        tester,
        load: (_) async => [
          for (var i = 0; i < 24; i++)
            LyricLine(LyricLine.untimed, 'Plain line ${i + 1}'),
        ],
      );
      expect(find.byType(DuoTerminalCodeSkin), findsOneWidget);
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      // 静态歌词走自己的 plain 列表，不交给会显示合成时间戳的歌词列表。
      expect(find.byType(TerminalLyricsList), findsNothing);

      final list = mainList(tester);
      expect(list.position.pixels, 0.0);
      expect(list.position.pixels, lessThan(list.position.maxScrollExtent));

      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(list.position.pixels, greaterThan(0));

      DuoUpperLink.instance.page(-1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(list.position.pixels, 0.0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'terminal skin paints the 1920x1080 viewport and the native queue preview',
    (tester) async {
      await mount(
        tester,
        size: const Size(1920, 1080),
        load: (_) async => [
          for (var i = 0; i < 8; i++)
            LyricLine(Duration(seconds: i * 7), 'Line ${i + 1}'),
        ],
      );
      expect(find.byType(DuoTerminalCodeSkin), findsOneWidget);
      expect(tester.takeException(), isNull);
      // 原生队列的预告进了左栏队列块。
      sink.success({
        ..._song,
        'upcoming': [
          {'id': 'next', 'title': 'Next tune', 'artist': 'Someone'},
        ],
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Next tune'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('terminal skin keeps the idle bars when the track has no lyrics', (
    tester,
  ) async {
    await mount(tester, load: (_) async => const []);
    expect(find.byType(DuoTerminalCodeSkin), findsOneWidget);
    // 无歌词：起伏方块放在左栏，歌词块只剩头部结果行。
    expect(find.byType(TerminalIdleBars), findsOneWidget);
    expect(find.byType(TerminalLyricsList), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
