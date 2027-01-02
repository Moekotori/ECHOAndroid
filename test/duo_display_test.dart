import 'dart:async';
import 'dart:ui' as ui;

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/duo/duo_display.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_catbot.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_chat.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_hyperlane.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_metro.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_phosphor.dart';
import 'package:echo_mobile/features/duo/skins/duo_skin_terminal_code.dart';
import 'package:echo_mobile/features/lyrics/backdrops/artwork_print.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_deck.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_instruments.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_page.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_bubble.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_composer.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_header.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_page.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_art.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_backdrop.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_caption.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_look.dart';
import 'package:echo_mobile/features/lyrics/hyperlane/hyperlane_stage.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/lyrics/phosphor/phosphor_crt.dart';
import 'package:echo_mobile/features/lyrics/styles/aurora_style.dart';
import 'package:echo_mobile/features/lyrics/styles/catbot_style.dart';
import 'package:echo_mobile/features/lyrics/styles/chat_style.dart';
import 'package:echo_mobile/features/lyrics/styles/groove_record.dart';
import 'package:echo_mobile/features/lyrics/styles/hyperlane_style.dart';
import 'package:echo_mobile/features/lyrics/styles/legacy_player_lyrics.dart';
import 'package:echo_mobile/features/lyrics/styles/retro_player_lyrics.dart';
import 'package:echo_mobile/features/lyrics/styles/terminal_style.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_chrome.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_lyrics_list.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_page.dart';
import 'package:echo_mobile/features/player/hyperlane_player.dart';
import 'package:echo_mobile/features/player/metro_player.dart';
import 'package:echo_mobile/features/player/metro_route_view.dart';
import 'package:echo_mobile/features/player/phosphor_controls.dart';
import 'package:echo_mobile/features/player/phosphor_player.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/poster_artwork.dart';
import 'package:echo_mobile/features/player/record_sleeve.dart';
import 'package:echo_mobile/features/player/scrapbook_artwork.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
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

/// One pixel of the mounted screen (device pixel ratio 1), as ARGB.
Future<int> samplePixel(
  WidgetTester tester, {
  int x = 3,
  int y = 3,
}) async {
  final argb = await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot-root')),
    );
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = data!.buffer.asUint8List();
      final i = (y * image.width + x) * 4;
      return (px[i + 3] << 24) | (px[i] << 16) | (px[i + 1] << 8) | px[i + 2];
    } finally {
      image.dispose();
    }
  });
  return argb!;
}

void expectColorNear(
  int actual,
  Color expected, {
  int tolerance = 24,
  String? reason,
}) {
  final e = expected.toARGB32();
  int diff(int shift) =>
      (((actual >> shift) & 0xff) - ((e >> shift) & 0xff)).abs();
  expect(
    diff(24) <= tolerance &&
        diff(16) <= tolerance &&
        diff(8) <= tolerance &&
        diff(0) <= tolerance,
    isTrue,
    reason:
        'colour ${actual.toRadixString(16).padLeft(8, '0')} vs '
        '${e.toRadixString(16).padLeft(8, '0')} $reason',
  );
}

void expectColorFar(int a, int b, {String? reason}) {
  int diff(int shift) => (((a >> shift) & 0xff) - ((b >> shift) & 0xff)).abs();
  expect(
    diff(16) > 40 || diff(8) > 40 || diff(0) > 40,
    isTrue,
    reason: 'colours look alike $a $b $reason',
  );
}

void main() {
  late PlayerController player;
  late PlayerOptions options;
  late SettingsController settings;
  late MockStreamHandlerEventSink sink;
  late ValueNotifier<bool> local;
  late DuoSession session;
  late List<String> commands;
  late List<bool> display;

  Future<void> mount(
    WidgetTester tester, {
    required bool readOnly,
    required Future<List<LyricLine>> Function(String) load,
    Map<String, Object> prefs = const {},
  }) async {
    DuoUpperLink.instance.reset();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(833, 468);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = tester.binding.defaultBinaryMessenger;
    const events = EventChannel('app.echo.platform/playback/state');
    const methods = MethodChannel('app.echo.platform/playback');
    commands = [];
    display = [];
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
      commands.add(call.method);
      return null;
    });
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
      onDisplay: display.add,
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
              key: const ValueKey('shot-root'),
              child: PlayerPage(
                displayOnly: readOnly,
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

  testWidgets(
    'upper panel is read only; stale lyrics cannot return after the queue is cleared',
    (tester) async {
      final lateLines = Completer<List<LyricLine>>();
      await mount(
        tester,
        readOnly: true,
        load: (id) async {
          if (id == 'next') return lateLines.future;
          return const [
            LyricLine(Duration.zero, 'Line one'),
            LyricLine(Duration(seconds: 9), 'Line two'),
          ];
        },
      );
      expect(find.byType(DuoDisplay), findsOneWidget);
      expect(find.byType(CoverImage), findsOneWidget);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(find.byType(SeekLine), findsNothing);
      expect(find.bySemanticsLabel('播放设置'), findsNothing);
      expect(find.text('双屏歌词'), findsNothing);
      final clock = tester.widget<LyricsView>(find.byType(LyricsView)).clock;
      expect(clock.active, isFalse, reason: 'The native player is paused');
      sink.success({..._song, 'playing': true});
      await tester.pump();
      await tester.pump();
      expect(clock.active, isTrue);
      settings.setAll({
        'estimateWordTiming': true,
        'highlightRomanization': false,
      });
      sink.success(_song);
      await tester.pump();
      await tester.pump();
      expect(clock.active, isFalse);
      final view = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(view.estimateWordTiming, isTrue);
      expect(view.highlightRomanization, isFalse);
      await tester.tapAt(const Offset(610, 250));
      await tester.dragFrom(const Offset(610, 180), const Offset(0, 200));
      await tester.pump();
      expect(commands, isEmpty);
      expect(player.position, const Duration(seconds: 3));
      sink.success({
        ..._song,
        'trackId': 'next',
        'title': 'Next',
        'queueIndex': 1,
      });
      await tester.pump(); // Deliver the native EventChannel notification.
      expect(player.track?.id, 'next');
      await tester.pump(); // Rebuild the PlayerScope dependents.
      expect(find.text('Next'), findsOneWidget);
      sink.success({
        ..._song,
        'trackId': null,
        'queueIndex': null,
        'queueRevision': 6,
      });
      await tester.pump();
      lateLines.complete(const [LyricLine(Duration.zero, 'Late line')]);
      await tester.pump();
      expect(find.text('等待播放'), findsOneWidget);
      expect(find.byType(LyricsView), findsNothing);
      expect(tester.widget<DuoDisplay>(find.byType(DuoDisplay)).clock, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'playback settings expose the opt-in only with a local output; wait for ready and restore on exit',
    (tester) async {
      await mount(tester, readOnly: false, load: (_) async => []);
      final messenger = tester.binding.defaultBinaryMessenger;
      Future<void> deliver(Map data) async {
        await messenger.handlePlatformMessage(
          duoBridge.name,
          duoBridge.codec.encodeMessage(data),
          (_) {},
        );
        await tester.pump();
      }

      await tester.tap(find.bySemanticsLabel('播放设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      expect(find.text('双屏歌词'), findsOneWidget);
      local.value = false;
      await tester.pump();
      expect(find.text('双屏歌词'), findsNothing);
      local.value = true;
      await tester.pump();
      await deliver({'type': 'available', 'available': false});
      expect(find.text('双屏歌词'), findsNothing);
      await deliver({'type': 'available', 'available': true});
      await tester.tap(find.text('双屏歌词'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
      expect(commands, contains('start'));
      expect(display, isEmpty);
      await deliver({'type': 'ready', 'engineId': 1});
      expect(display, [true]);
      expect(commands, containsAll(['queueSnapshot', 'playback']));
      await deliver({'type': 'detached', 'engineId': 1, 'reason': 'exit'});
      expect(display, [true, false]);
      expect(session.available, isTrue);
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'upper panel takes its backdrop and text colours from the shared lyrics style',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'type_poster'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      final d = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      expect(d.style, isA<LegacyPlayerLyrics>());
      expect(d.style.name, 'type_poster');
      final hue = d.track!.cover.hue;
      final tone = d.style.backdrop.surface(EchoColors.dark, hue);
      var view = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(view.surface.ink, tone.ink);
      expect(view.surface.dim, tone.dim);
      expect(
        view.surface.accent,
        tone.ink,
        reason: 'coverAccent is off by default: accent falls back to ink',
      );
      expect(tone.ink, isNot(const Color(0xFFFFFFFF)));
      final paperPx = await samplePixel(tester);
      expectColorNear(
        paperPx,
        tone.chrome!.bg,
        tolerance: 48,
        reason: 'type_poster paints its paper backdrop, not the old flat dark',
      );

      settings.setAll({'coverAccent': true});
      await tester.pump();
      view = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(view.surface.accent, tone.accent);

      settings.setAll({'lyricsStyle': '唱片内页'});
      await tester.pump();
      final sleeve = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      expect(sleeve.style, isA<RetroPlayerLyrics>());
      final sleeveTone = sleeve.style.backdrop.surface(
        EchoColors.dark,
        hue,
      );
      view = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(view.surface.ink, sleeveTone.ink);
      expect(view.surface.dim, sleeveTone.dim);
      expect(view.surface.accent, sleeveTone.accent);
      final sleevePx = await samplePixel(tester);
      expectColorNear(
        sleevePx,
        sleeveTone.chrome!.bg,
        tolerance: 3,
        reason: '唱片内页 paints its paper colour',
      );

      settings.setAll({'lyricsStyle': '流光'});
      await tester.pump();
      final aurora = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      expect(aurora.style, isA<AuroraLyrics>());
      final auroraTone = aurora.style.backdrop.surface(
        EchoColors.dark,
        hue,
      );
      view = tester.widget<LyricsView>(find.byType(LyricsView));
      expect(view.surface.ink, auroraTone.ink);
      expect(view.surface.ink, const Color(0xFFFFFFFF));
      final auroraPx = await samplePixel(tester);
      expectColorFar(
        auroraPx,
        sleevePx,
        reason: '流光 is a dark backdrop, not the sleeve paper',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'empty state copy and placeholder share the backdrop surface and the style stays painted',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'type_poster'},
        load: (_) async => const [],
      );
      sink.success({
        ..._song,
        'trackId': null,
        'queueIndex': null,
        'queueRevision': 6,
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('等待播放'), findsOneWidget);
      expect(find.text('ECHO'), findsOneWidget);
      final d = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      expect(d.clock, isNull);
      final tone = d.style.backdrop.surface(
        EchoColors.dark,
        const CoverArt(0).hue,
      );
      expect(
        tester.widget<Text>(find.text('ECHO')).style!.color,
        tone.ink,
      );
      expect(
        tester.widget<Text>(find.text('等待播放')).style!.color,
        tone.dim,
      );
      final icon = tester.widget<Icon>(find.byIcon(Icons.album_rounded));
      expect(
        icon.color!.toARGB32(),
        tone.ink.withValues(alpha: .72).toARGB32(),
      );
      final px = await samplePixel(tester);
      expectColorNear(
        px,
        tone.chrome!.bg,
        tolerance: 48,
        reason: 'empty state still paints the style backdrop',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'loading and no-lyrics copy keep the same ink, accent and dim colours',
    (tester) async {
      final pending = Completer<List<LyricLine>>();
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'scrapbook'},
        load: (_) => pending.future,
      );
      DuoDisplay display() =>
          tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      List<Color?> copyColors() => [
        for (final element in find
            .descendant(
              of: find.byType(DuoDisplay),
              matching: find.byType(Text),
            )
            .evaluate())
          (element.widget as Text).style?.color,
      ];

      final loadingTone = display().style.backdrop.surface(
        EchoColors.dark,
        display().track!.cover.hue,
      );
      expect(find.byType(LyricsView), findsNothing);
      expect(copyColors(), [
        loadingTone.ink,
        loadingTone.ink,
        loadingTone.dim,
      ]);

      pending.complete(const []);
      await tester.pump();
      final noLyricsTone = display().style.backdrop.surface(
        EchoColors.dark,
        display().track!.cover.hue,
      );
      expect(find.byType(LyricsView), findsNothing);
      expect(copyColors(), [
        noLyricsTone.ink,
        noLyricsTone.ink,
        noLyricsTone.dim,
      ]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'afterglow alone keeps the aurora fallback on the upper panel',
    (tester) async {
      // 其余九个整页样式都改为只读投影（P5 §10）：消息与 Terminal Code 为
      // 试点，CatBot:3、Hyperlane 四种、地铁线路、终端为第二批；只剩
      // Afterglow 不投影、回落流光。
      final fallback = LyricsAppearance.styles
          .where(
            (s) =>
                s.ownsPlayer &&
                s is! ChatLyrics &&
                s is! TerminalLyrics &&
                s is! CatbotLyrics &&
                s is! HyperlaneLyrics &&
                s.name != RetroPlayerLyrics.metro &&
                s.name != RetroPlayerLyrics.terminal,
          )
          .toList();
      expect(fallback, hasLength(1));
      expect(fallback.single.name, 'Afterglow');
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': fallback.first.name},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      for (final s in fallback) {
        settings.setAll({'lyricsStyle': s.name});
        await tester.pump();
        final d = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
        expect(d.style.name, '流光', reason: s.name);
        expect(d.style, isA<AuroraLyrics>(), reason: s.name);
        final view = tester.widget<LyricsView>(find.byType(LyricsView));
        expect(view.surface.ink, const Color(0xFFFFFFFF), reason: s.name);
        expect(tester.takeException(), isNull, reason: s.name);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'all twelve non-owns-player styles paint without error and colour lines from their backdrop',
    (tester) async {
      final styles = LyricsAppearance.styles
          .where((s) => !s.ownsPlayer)
          .toList();
      expect(styles, hasLength(12));
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': styles.first.name},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      for (final s in styles) {
        settings.setAll({'lyricsStyle': s.name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final d = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
        expect(d.style.name, s.name);
        final tone = s.backdrop.surface(
          EchoColors.dark,
          d.track!.cover.hue,
        );
        // 唱槽螺旋的歌词区被 GrooveLyricsStage 换成唱片（与单屏横屏一致），
        // 列表只是放不下时的回落配置，不再挂树。
        final LyricsView view;
        if (s.name == 'groove_spiral') {
          view =
              tester.widget<GrooveLyricsStage>(
                    find.byType(GrooveLyricsStage),
                  ).child
                  as LyricsView;
        } else {
          view = tester.widget<LyricsView>(find.byType(LyricsView));
        }
        expect(view.surface.ink, tone.ink, reason: s.name);
        expect(view.surface.dim, tone.dim, reason: s.name);
        expect(view.surface.accent, tone.ink, reason: s.name);
        expect(tester.takeException(), isNull, reason: s.name);
      }
      expect(find.byType(CoverImage), findsWidgets);
      expect(find.byType(AbsorbPointer), findsWidgets);
      expect(find.byType(ExcludeFocus), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'groove spiral projects the single-screen record stage and artwork read-only',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'groove_spiral'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      final d = tester.widget<DuoDisplay>(find.byType(DuoDisplay));
      expect(find.byType(GrooveLyricsStage), findsOneWidget);
      final stage = tester.widget<GrooveLyricsStage>(
        find.byType(GrooveLyricsStage),
      );
      expect(stage.cover, d.track!.cover);
      expect(stage.duration, const Duration(seconds: 180));
      expect(stage.playing, isFalse);
      expect(stage.loading, isFalse);
      // 唱片区就是歌词本体：列表只是回落配置，seek 已被 AbsorbPointer 拦住。
      final view = stage.child as LyricsView;
      final tone = d.style.backdrop.surface(
        EchoColors.dark,
        d.track!.cover.hue,
      );
      expect(view.surface.ink, tone.ink);
      // 两个唱片：左侧画作一个（无 clock，随播放旋转），歌词区一个（带 clock）。
      final records = tester
          .widgetList<GrooveRecord>(find.byType(GrooveRecord))
          .toList();
      expect(records, hasLength(2));
      final artworkRecord = records.singleWhere((r) => r.clock == null);
      expect(artworkRecord.playing, isFalse);
      expect(artworkRecord.current, contains('Current track'));
      expect(records.where((r) => r.clock != null), hasLength(1));
      // 横排一大一小：装饰唱片照作者单屏的上限（至多半屏高），歌词唱片更大。
      final artworkSide = tester
          .getSize(find.byWidget(artworkRecord))
          .shortestSide;
      final lyricSide = tester
          .getSize(find.byWidget(records.last))
          .shortestSide;
      expect(
        artworkSide,
        lessThanOrEqualTo(tester.getSize(find.byType(DuoDisplay)).height / 2),
      );
      expect(artworkSide, lessThan(lyricSide));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'groove spiral captions carry only the translation, under the lyric record',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'groove_spiral'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one', translation: '第一句译文'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      // 歌词本体沿唱槽转；右碟下的字幕条是作者舞台的翻译/音译区，内容只有
      // 当前行的翻译——没有翻译的歌那里就是空的，不是漏画。
      final caption = find.text('第一句译文');
      expect(caption, findsOneWidget);
      final record = tester.getRect(
        find.byWidget(
          tester.widgetList<GrooveRecord>(find.byType(GrooveRecord)).last,
        ),
      );
      expect(tester.getRect(caption).top, greaterThanOrEqualTo(record.bottom));
      expect(tester.getRect(caption).bottom, lessThanOrEqualTo(468));
      settings.setAll({'translation': false});
      // 作者的 AnimatedSwitcher 留着旧字幕淡出，等退场动画走完再找。
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('第一句译文'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'record sleeve projects the lyrics heading and the square sleeve artwork',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': '唱片内页'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(RecordSleeveLyricsHeading), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(RecordSleeveLyricsHeading),
          matching: find.text('Current track'),
        ),
        findsOneWidget,
      );
      // 唱片袋画作：方角、无边框，与单屏 _Artwork(sleeve: true) 一致。
      final covers = tester
          .widgetList<CoverImage>(find.byType(CoverImage))
          .toList();
      expect(
        covers.where((c) => c.radius == 0 && !c.border),
        isNotEmpty,
        reason: 'the sleeve artwork loses the rounded corners and border',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'type poster shares the single-screen hue seed, poster artwork and paper heading',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'type_poster'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      // 取色走 PosterPalette（与单屏同源）；测试里没有读出主色时回落封面种子色相。
      expect(find.byType(PosterArtwork), findsOneWidget);
      // 纸面标题头与单屏 lyricsHeader 同款：23 号标题 + 13 号艺人。
      expect(find.text('Current track'), findsOneWidget);
      final headingTitle = tester.widget<Text>(find.text('Current track'));
      expect(headingTitle.style?.fontSize, 23);
      expect(
        find.text('Artist'),
        findsNWidgets(2),
        reason: 'heading artist and the poster band credit both render',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'scrapbook projects the handwritten heading and the polaroid artwork',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'scrapbook'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(ScrapbookLyricHeading), findsOneWidget);
      expect(find.byType(ScrapbookPhoto), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'full cover, immersive and the artwork prints receive the opened veil and animated artwork',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      for (final name in ['full_cover', '沉浸风格', 'halftone']) {
        settings.setAll({'lyricsStyle': name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          tester.widget<DuoDisplay>(find.byType(DuoDisplay)).style.name,
          name,
        );
        // 上屏没有翻页：纱按歌词页完全展开传，动效开关与单屏相同。
        final line = ValueNotifier<int>(0);
        final scene = DuoDisplay.sceneFor(
          cover: CoverArt(0),
          hue: 0,
          colors: EchoColors.dark,
          line: line,
          playing: false,
        );
        expect(scene.reveal!(), 1, reason: name);
        expect(scene.revealChanges, isNull, reason: name);
        expect(scene.animateArtwork, isTrue, reason: name);
        line.dispose();
        if (name == 'halftone') {
          final print = tester.widget<ArtworkPrint>(
            find.byType(ArtworkPrint),
          );
          expect(print.animate, isTrue, reason: name);
          expect(print.playing, isFalse, reason: name);
        }
        expect(tester.takeException(), isNull, reason: name);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'skins draw no controls and block touch, focus and semantics',
    (tester) async {
      const styles = ['消息', 'Terminal Code', 'CatBot:3', 'hyperlaneSp'];
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': styles.first},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      for (final name in styles) {
        settings.setAll({'lyricsStyle': name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        final reason = name;
        for (final type in [
          IconButton,
          TextButton,
          Switch,
          TextField,
          Slider,
          Checkbox,
        ]) {
          expect(find.byType(type), findsNothing, reason: '$name: $type');
        }
        // 三层只读包裹都得上屏正文的外面；组件自己带的 ExcludeSemantics 不算。
        final content = find.byKey(duoUpperContentKey);
        expect(content, findsOneWidget, reason: reason);
        // Navigator 自己也有一只 AbsorbPointer，离正文最近的那只才是上屏的根。
        final absorbers = tester
            .widgetList<AbsorbPointer>(
              find.ancestor(of: content, matching: find.byType(AbsorbPointer)),
            )
            .toList();
        expect(absorbers.first.absorbing, isTrue, reason: reason);
        expect(
          find.ancestor(of: content, matching: find.byType(ExcludeFocus)),
          findsOneWidget,
          reason: reason,
        );
        expect(
          find.ancestor(of: content, matching: find.byType(ExcludeSemantics)),
          findsOneWidget,
          reason: reason,
        );
        expect(tester.takeException(), isNull, reason: reason);
      }
      await tester.tapAt(const Offset(610, 250));
      await tester.dragFrom(const Offset(610, 180), const Offset(0, 200));
      await tester.pump();
      expect(commands, isEmpty);
      expect(player.playing, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'chat style builds the button-free chat skin on the upper panel',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': '消息'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(DuoChatSkin), findsOneWidget);
      // 作者的整页与它的控件（顶栏、底部输入条）都不再出现。
      for (final type in [ChatLyricsPage, ChatHeader, ChatComposer]) {
        expect(find.byType(type), findsNothing);
      }
      expect(find.byType(ChatBubble), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'terminal code builds the button-free terminal skin on the upper panel',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': 'Terminal Code'},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(DuoTerminalCodeSkin), findsOneWidget);
      for (final type in [
        TerminalLyricsPage,
        TerminalTopBar,
        TerminalKey,
        TerminalPlayhead,
      ]) {
        expect(find.byType(type), findsNothing);
      }
      expect(find.byType(TerminalLyricsList), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'catbot style builds the button-free catbot skin on the upper panel',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': CatbotLyrics.id},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(DuoCatbotSkin), findsOneWidget);
      expect(find.byType(CatbotLyricsPage), findsNothing);
      expect(
        find.byType(CatbotWaveform),
        findsNothing,
        reason: 'the waveform is a seek bar: it goes',
      );
      expect(find.byType(CatbotDeck), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the four hyperlane looks build cover, full lyrics and spectrum',
    (tester) async {
      const looks = [
        (HyperlaneLook.hyperlaneSp, 'hyperlaneSp'),
        (HyperlaneLook.starflow, 'starflow'),
        (HyperlaneLook.prismFlip, 'prismFlip'),
        (HyperlaneLook.mirrorPulse, 'mirrorPulse'),
      ];
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': looks.first.$2},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      for (final (look, name) in looks) {
        settings.setAll({'lyricsStyle': name});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.byType(DuoHyperlaneSkin), findsOneWidget, reason: name);
        expect(
          tester.widget<DuoHyperlaneSkin>(find.byType(DuoHyperlaneSkin)).look,
          look,
          reason: name,
        );
        for (final type in [HyperlanePlayer, HyperlaneStage, HyperlaneCaption]) {
          expect(find.byType(type), findsNothing, reason: name);
        }
        expect(find.byType(HyperlaneBackdrop), findsOneWidget, reason: name);
        expect(find.byType(HyperlaneArt), findsOneWidget, reason: name);
        expect(find.byType(LyricsView), findsOneWidget, reason: name);
        expect(tester.takeException(), isNull, reason: name);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'metro style builds the route view without the console',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': RetroPlayerLyrics.metro},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(DuoMetroSkin), findsOneWidget);
      expect(find.byType(MetroPlayer), findsNothing);
      expect(find.byType(MetroRouteView), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phosphor terminal style builds the crt skin without the key panel',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': RetroPlayerLyrics.terminal},
        load: (_) async => const [
          LyricLine(Duration.zero, 'Line one'),
          LyricLine(Duration(seconds: 9), 'Line two'),
        ],
      );
      expect(find.byType(DuoPhosphorSkin), findsOneWidget);
      expect(find.byType(PhosphorPlayer), findsNothing);
      expect(find.byType(PhosphorControls), findsNothing);
      expect(find.byType(PhosphorScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'skins fall back to the duo display once the queue is cleared',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': '消息'},
        load: (_) async => const [],
      );
      // 有曲没歌词时皮肤自己出空态；清空队列后没有画面内容，回落面板空态。
      expect(find.byType(DuoChatSkin), findsOneWidget);
      sink.success({
        ..._song,
        'trackId': null,
        'queueIndex': null,
        'queueRevision': 6,
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('等待播放'), findsOneWidget);
      expect(find.byType(DuoDisplay), findsOneWidget);
      expect(find.byType(DuoChatSkin), findsNothing);
      expect(DuoUpperLink.instance.staticLyrics, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'static lyrics on the panel start from the top and page from the deck',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        load: (_) async => [
          for (var i = 0; i < 40; i++) LyricLine(LyricLine.untimed, '静态 $i'),
        ],
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(LyricsView),
          matching: find.byType(Scrollable),
        ),
      );
      // 作者的列表把静态歌词的锚点停在末行；上屏改为从头开始。
      expect(scroll.position.pixels, moreOrLessEquals(scroll.position.minScrollExtent, epsilon: .5));
      final top = scroll.position.pixels;
      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final paged = scroll.position.pixels;
      expect(paged, greaterThan(top));
      // A second press before the first animation advances must still count.
      DuoUpperLink.instance.page(1);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        scroll.position.pixels,
        moreOrLessEquals(
          paged + 1.6 * scroll.position.viewportDimension,
          epsilon: 1,
        ),
      );
      DuoUpperLink.instance.page(-1);
      DuoUpperLink.instance.page(-1);
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(scroll.position.pixels, lessThan(paged));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(DuoUpperLink.instance.staticLyrics, isFalse);
    },
  );

  testWidgets(
    'static lyrics on the catbot deck step the current line from the deck',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': CatbotLyrics.id},
        load: (_) async => [
          for (var i = 0; i < 12; i++) LyricLine(LyricLine.untimed, '静态 $i'),
        ],
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      // 歌词台同屏两句：合成时间轴上行号就是当前句，翻一页推进两句。
      int line() =>
          tester.widget<CatbotDeck>(find.byType(CatbotDeck)).clock.value;
      expect(line(), 0);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 2);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 4);
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      expect(line(), 2);
      // 两头都停住。
      DuoUpperLink.instance.page(-1);
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      expect(line(), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  test('duo upper link claim ownership survives stale releases', () {
    final link = DuoUpperLink.instance..reset();
    addTearDown(link.reset);
    var notified = 0;
    void count() => notified++;
    link.addListener(count);
    final a = Object();
    final b = Object();
    link.claimStatic(a);
    expect(link.staticLyrics, isTrue);
    expect(notified, 1);
    link.claimStatic(a);
    expect(notified, 1, reason: 'the same claimant claims again without noise');
    link.claimStatic(b);
    expect(notified, 2, reason: 'a new claimant replaces the old one');
    expect(link.staticLyrics, isTrue);
    link.releaseStatic(a);
    expect(notified, 2, reason: 'the replaced claimant cannot release');
    expect(link.staticLyrics, isTrue);
    link.releaseStatic(b);
    expect(notified, 3);
    expect(link.staticLyrics, isFalse);
    link.releaseStatic(b);
    expect(notified, 3, reason: 'a second release is a no-op');
    link.releaseStatic(Object());
    expect(notified, 3, reason: 'a stranger cannot release');
  });

  testWidgets(
    'a track change restarts the static deck from its first line',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': CatbotLyrics.id},
        load: (id) async => [
          for (var i = 0; i < 12; i++)
            LyricLine(LyricLine.untimed, id == 'sample' ? '\u7532 $i' : '\u4e59 $i'),
        ],
      );
      int line() =>
          tester.widget<CatbotDeck>(find.byType(CatbotDeck)).clock.value;
      DuoUpperLink.instance.page(1);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 4);

      // 换曲：行号归零，认领保持，翻页照新词走。
      sink.success({..._song, 'trackId': 'next', 'queueRevision': 6});
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(line(), 0);
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the metro deck pages four lines at a time and stops at both ends',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': RetroPlayerLyrics.metro},
        load: (_) async => [
          for (var i = 0; i < 12; i++) LyricLine(LyricLine.untimed, '站 $i'),
        ],
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      int line() => tester
          .widget<MetroRouteView>(find.byType(MetroRouteView))
          .clock
          .value;
      expect(line(), 0);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 4);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 8);
      DuoUpperLink.instance.page(1);
      await tester.pump();
      expect(line(), 11, reason: '末行停住');
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      expect(line(), 7);
      for (var i = 0; i < 3; i++) {
        DuoUpperLink.instance.page(-1);
      }
      await tester.pump();
      expect(line(), 0, reason: '首行停住');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'static lyrics in the chat skin page from the deck and land back',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': '消息'},
        load: (_) async => [
          for (var i = 0; i < 60; i++) LyricLine(LyricLine.untimed, '消息 $i'),
        ],
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(DuoChatSkin),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scroll.position.hasContentDimensions, isTrue);
      final top = scroll.position.pixels;
      DuoUpperLink.instance.page(1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final paged = scroll.position.pixels;
      expect(paged, greaterThan(top));
      DuoUpperLink.instance.page(-1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(scroll.position.pixels, lessThan(paged));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'switching skins never drops the static lyrics claim mid-frame',
    (tester) async {
      await mount(
        tester,
        readOnly: true,
        prefs: {'lyricsStyle': '消息'},
        load: (_) async => [
          for (var i = 0; i < 20; i++) LyricLine(LyricLine.untimed, '消息 $i'),
        ],
      );
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      // 新上屏先挂、旧上屏后卸：认领在同一帧内换手，中间不得断开，
      // 否则下屏的翻页键会闪一下、会话也会多发两条 lyrics 消息。
      var flap = false;
      void watch() {
        if (!DuoUpperLink.instance.staticLyrics) flap = true;
      }

      DuoUpperLink.instance.addListener(watch);
      settings.setAll({'lyricsStyle': CatbotLyrics.id});
      await tester.pump();
      await tester.pump();
      DuoUpperLink.instance.removeListener(watch);
      expect(flap, isFalse, reason: '样式切换期间静态歌词认领不断开');
      expect(find.byType(DuoCatbotSkin), findsOneWidget);
      expect(find.byType(DuoChatSkin), findsNothing);
      expect(DuoUpperLink.instance.staticLyrics, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
