import 'dart:async';

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/duo/duo_display.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/lyrics/lyric_line.dart';
import 'package:echo_mobile/features/lyrics/lyrics_view.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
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
  late List<String> commands;
  late List<bool> display;

  Future<void> mount(
    WidgetTester tester, {
    required bool readOnly,
    required Future<List<LyricLine>> Function(String) load,
  }) async {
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
            home: PlayerPage(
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
}
