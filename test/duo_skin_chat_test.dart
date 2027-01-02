import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_chat.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_bubble.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_composer.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_header.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_page.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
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
    Map<String, Object> prefs = const {'lyricsStyle': '消息'},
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
      of: find.byType(DuoChatSkin),
      matching: find.byType(Scrollable),
    ).first,
  );

  testWidgets(
    'chat skin hangs the conversation read-only and no control ever appears',
    (tester) async {
      await mount(
        tester,
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      // 走的是皮肤拼装，不是作者的整页。
      expect(find.byType(ChatLyricsPage), findsNothing);
      expect(find.byType(DuoChatSkin), findsOneWidget);
      // 播放位置 3s：第一句是正在唱的 live 气泡，整句已按字打完。
      expect(find.byType(ChatBubble), findsOneWidget);
      expect(find.byType(ChatTypedText), findsOneWidget);
      expect(find.byType(ChatHeader), findsNothing);
      expect(find.byType(ChatComposer), findsNothing);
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
      // 气泡没接 onTap / onDoubleTap：皮肤里一个手势识别器都没有。
      expect(
        find.descendant(
          of: find.byType(DuoChatSkin),
          matching: find.byType(GestureDetector),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // 距下一句 0.5s：歌手开始「输入」，下一句是打字点的 live 气泡。
      // 入场动画长出高度需要几帧，先等它收尾再找控件。
      sink.success({..._song, 'positionMs': 8500});
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(ChatTypingDots), findsOneWidget);
      // 两句都是 live：前一句正在唱（current），下一句在打字（pending）。
      expect(find.byType(ChatLiveText), findsNWidgets(2));
      expect(find.byType(ChatBubble), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'plain lyrics show every bubble and the main list scrolls one page per flip',
    (tester) async {
      await mount(
        tester,
        load: (_) async => [
          for (var i = 0; i < 16; i++)
            LyricLine(LyricLine.untimed, 'Plain line ${i + 1}'),
        ],
      );
      expect(find.byType(DuoChatSkin), findsOneWidget);
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      expect(find.byType(ChatBubble), findsWidgets);
      // 静态歌词不走打字机，也不反向。
      expect(find.byType(ChatTypingDots), findsNothing);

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

  testWidgets('chat skin paints the 1920x1080 viewport without overflow', (
    tester,
  ) async {
    await mount(
      tester,
      size: const Size(1920, 1080),
      load: (_) async => const [
        LyricLine(Duration.zero, 'Line one'),
        LyricLine(Duration(seconds: 9), 'Line two'),
        LyricLine(Duration(seconds: 21), 'Line three'),
      ],
    );
    expect(find.byType(DuoChatSkin), findsOneWidget);
    expect(find.byType(ChatBubble), findsOneWidget);
    expect(tester.takeException(), isNull);
    sink.success({..._song, 'playing': true, 'positionMs': 30000});
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
