import 'package:flutter/widgets.dart' show Locale, Scrollable;
import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/settings/playback_dsp_binding.dart';
import 'package:echo_mobile/features/settings/equalizer_presets.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/features/settings/settings_store.dart';
import 'package:echo_mobile/preview/sample_library.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const methods = MethodChannel('app.echo.platform/playback');
  const events = EventChannel('app.echo.platform/playback/state');

  testWidgets('a radio station keeps its ID while now-playing changes', (
    tester,
  ) async {
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    const cover = CoverArt(42);
    player.expectBroadcast(
      const Track(
        id: 'radio:station',
        title: 'Station',
        artist: 'Jazz',
        album: '',
        duration: Duration.zero,
        quality: AudioQuality.lossy('AAC', ''),
        cover: cover,
        indexKey: '#',
      ),
    );
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pump();

    const station = {
      'trackId': 'radio:station',
      'title': 'Station',
      'artist': 'stream.example',
      'playing': true,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 0,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    };
    sink.success(station);
    await tester.pump();
    expect(player.track?.title, 'Station');
    expect(player.track?.artist, 'Jazz');

    sink.success({...station, 'title': 'Live track', 'artist': 'Live artist'});
    await tester.pump();
    expect(player.track?.id, 'radio:station');
    expect(player.track?.title, 'Live track');
    expect(player.track?.artist, 'Live artist');
    expect(identical(player.track?.cover, cover), isTrue);

    sink.success(station);
    await tester.pump();
    expect(player.track?.title, 'Station');
    expect(player.track?.artist, 'Jazz');
  });

  test('shuffle keeps its queue scope until full-library mode is selected', () {
    final [a, b, c] = SampleLibrary().local.take(3).toList();
    final player = PlayerController(sampleLibrary: [a, b, c]);
    addTearDown(player.dispose);
    player.play(a, queue: [a, b]);
    player.playMode = PlayMode.shuffle;
    player.next();
    expect(player.track, b);
    player.next();
    expect(player.track, a);
    player.setSampleShuffleRule(LocalShuffleRule.complete, 25);
    expect(player.shuffledNext, c);
    player.next();
    expect(player.track, c);
    player.previous();
    expect(player.track, a);
  });

  testWidgets(
    'a local tag refresh replaces queued display data without issuing playback commands',
    (tester) async {
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, listener) {
            sink = listener;
          },
        ),
      );
      final player = PlayerController(playback: LocalPlayback.device!);
      addTearDown(() {
        player.dispose();
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(methods, null);
      });
      await tester.pump();
      final track = SampleLibrary().local.first;
      player.play(track);
      await tester.pump();
      expect(calls.map((call) => call.method), ['play']);
      final native = {
        'trackId': track.id,
        'title': 'Renamed',
        'artist': 'New artist',
        'localTagsUpdated': true,
        'tagTrackNumber': 12,
        'playing': true,
        'buffering': false,
        'positionMs': 20000,
        'durationMs': 120000,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': false,
        'exclusive': false,
        'output': 'system',
      };
      sink.success(native);
      await tester.pump();
      expect(player.track?.title, 'Renamed');
      expect(player.track?.artist, 'New artist');
      expect(player.track?.trackNumber, 12);
      expect(player.track?.cover.localTrackId, isNull);
      expect(player.track?.quality, same(track.quality));
      expect(player.playing, isTrue);
      sink.success({...native, 'positionMs': 20500});
      await tester.pump();
      expect(player.track?.title, 'Renamed');
      expect(calls.map((call) => call.method), ['play']);
    },
  );

  testWidgets(
    'album start preserves every ID, the selected occurrence and the restored mode',
    (tester) async {
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, listener) {
            sink = listener;
          },
        ),
      );
      final player = PlayerController(playback: LocalPlayback.device!);
      addTearDown(() {
        player.dispose();
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(methods, null);
      });
      await tester.pump();
      final [a, b, c] = SampleLibrary().local.take(3).toList();
      final state = {
        'trackId': a.id,
        'repeat': 'all',
        'shuffle': true,
        'queueIndex': 0,
        'queueRevision': 3,
        'positionMs': 12,
        'durationMs': 1000,
        'playing': false,
        'buffering': false,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': false,
        'exclusive': false,
        'output': 'system',
      };
      sink.success(state);
      await tester.pump();
      expect(player.playMode, PlayMode.shuffle);
      final album = [for (var i = 0; i < 248; i++) b, a, c, a];
      player.play(a, queue: album, startIndex: 250);
      await tester.pump();
      expect(calls.map((call) => call.method), ['play']);
      expect(
        calls.single.arguments['trackIds'],
        album.map((row) => row.id).toList(),
      );
      expect(calls.single.arguments['startIndex'], 250);
      sink.success({
        ...state,
        'shuffle': false,
        'repeat': 'off',
        'queueRevision': 4,
        'upcoming': [
          {'id': c.id, 'title': c.title, 'artist': c.artist},
        ],
      });
      await tester.pump();
      expect(player.playMode, PlayMode.sequential);
      expect(player.nativeState.upcoming.single.id, c.id);
    },
  );

  testWidgets('Android sleep timer follows the service across player pages', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    late MockStreamHandlerEventSink sink;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pump();
    const state = <String, Object?>{
      'trackId': 'same-track',
      'playing': true,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 60_000,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    };
    void publish(int minutes, {bool playing = true}) {
      sink.success({
        ...state,
        'sleepTimerMinutes': minutes,
        'playing': playing,
      });
    }

    publish(30);
    await tester.pump();
    final options = PlayerOptions(player: player, targets: [CastTarget.local]);
    expect(options.sleep, 30);
    options.sleep = 15;
    await tester.pump();
    expect(calls.single.method, 'setSleepTimer');
    expect(calls.single.arguments, {'minutes': 15});
    expect(options.sleep, 30);

    publish(15);
    await tester.pump();
    expect(options.sleep, 15);
    await tester.pump(const Duration(minutes: 16));
    expect(calls, hasLength(1));
    options.dispose();

    final reopened = PlayerOptions(player: player, targets: [CastTarget.local]);
    addTearDown(reopened.dispose);
    expect(reopened.sleep, 15);
    reopened.sleep = -1;
    await tester.pump();
    expect(calls.last.arguments, {'minutes': -1});
    publish(-1);
    await tester.pump();
    expect(reopened.sleep, -1);

    publish(0, playing: false);
    await tester.pump();
    expect(player.track?.id, 'same-track');
    expect(reopened.sleep, 0);
    expect(player.playing, isFalse);

    reopened.sleep = 0;
    await tester.pump();
    expect(calls.last.method, 'setSleepTimer');
    expect(calls.last.arguments, {'minutes': 0});
    expect(calls, hasLength(3));
  });

  testWidgets('restores and applies the audio mixing switch on Android', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'setMixWithOtherApps') calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.binding.setSurfaceSize(const Size(400, 860));
    final store = MemorySettingsStore({'mixWithOtherApps': true});
    final settings = await SettingsController.load(store);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
      await tester.binding.setSurfaceSize(null);
      settings.dispose();
    });

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(EchoApp(settings: settings));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls.single.arguments, {'enabled': true});

    await tester.tap(find.bySemanticsLabel('设置'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('声音与输出'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('与其他应用同时播放'));
    await tester.pump(const Duration(milliseconds: 350));

    expect(calls.map((call) => call.arguments), [
      {'enabled': true},
      {'enabled': false},
    ]);
    expect((await store.load())['mixWithOtherApps'], isFalse);
  });

  testWidgets('headphone and USB startup switches reach native playback', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (const {
        'setAudioRoutePolicy',
        'setUsbAutoRequest',
      }.contains(call.method)) {
        calls.add(call);
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.binding.setSurfaceSize(const Size(400, 860));
    final settings = SettingsController();
    addTearDown(() async {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
      await tester.binding.setSurfaceSize(null);
      settings.dispose();
    });

    await tester.pumpWidget(EchoApp(settings: settings));
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls.map((call) => call.method), [
      'setAudioRoutePolicy',
      'setUsbAutoRequest',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'pauseOnDisconnect': true, 'resumeOnReconnect': false},
      {'enabled': true},
    ]);

    calls.clear();
    settings.set('resumeOnReconnect', true);
    settings.set('usbAuto', false);
    await tester.pump();
    expect(calls.map((call) => call.method), [
      'setAudioRoutePolicy',
      'setUsbAutoRequest',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'pauseOnDisconnect': true, 'resumeOnReconnect': true},
      {'enabled': false},
    ]);
  });

  testWidgets('the shuffle picker sends desktop rules to native playback', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'setShuffleRule' || call.method == 'setPlayMode') {
        calls.add(call);
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.binding.setSurfaceSize(const Size(400, 860));
    final store = MemorySettingsStore({
      'tapAction': '加到队列末尾',
      'shuffleMode': '均匀洗牌',
    });
    final settings = await SettingsController.load(store);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
      await tester.binding.setSurfaceSize(null);
      settings.dispose();
    });

    Future<void> step() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
    }

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(EchoApp(settings: settings));
    await step();
    expect(calls.single.arguments, {'rule': 'avoidRecent', 'recentCount': 25});
    await tester.tap(find.bySemanticsLabel('设置'));
    await step();
    await tester.tap(find.text('播放'));
    await step();
    expect(find.text('点歌时'), findsNothing);

    expect(find.text('播放行为'), findsOneWidget);
    final picker = find.text('随机播放规则');
    await tester.scrollUntilVisible(
      picker,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(picker);
    await step();
    expect(find.text('不避重'), findsOneWidget);
    expect(find.text('完全随机'), findsOneWidget);
    await tester.tap(find.text('不避重'));
    await step();
    await step();
    expect(calls.last.arguments, {'rule': 'allowRepeats', 'recentCount': 0});

    await tester.tap(picker);
    await step();
    await tester.tap(find.text('避开最近 25 首'));
    await step();
    await step();
    expect(calls.last.arguments, {'rule': 'avoidRecent', 'recentCount': 25});

    await tester.tap(picker);
    await step();
    await tester.tap(find.text('避开最近 100 首'));
    await step();
    await step();
    expect(calls.last.arguments, {
      'rule': 'avoidRecent100',
      'recentCount': 100,
    });

    await tester.tap(picker);
    await step();
    await tester.tap(find.text('完全随机'));
    await step();
    await step();
    expect(calls[calls.length - 2].arguments, {
      'rule': 'complete',
      'recentCount': 100,
    });
    expect(calls.last.arguments, {'repeat': 'all', 'shuffle': true});
    await settings.flush();
    final reopened = await SettingsController.load(store);
    addTearDown(reopened.dispose);
    expect(reopened.shuffleRule, LocalShuffleRule.complete);
    expect(reopened.shuffleRecentCount, 100);
  });

  testWidgets('playback settings control the native transition options', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'setTrackTransitions') calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.binding.setSurfaceSize(const Size(400, 860));
    final store = MemorySettingsStore({
      'usbExclusive': true,
      'bitPerfect': true,
      'smartTransition': true,
      'crossfade': 8,
      'playPauseFade': false,
    });
    final settings = await SettingsController.load(store);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
      await tester.binding.setSurfaceSize(null);
      settings.dispose();
    });

    tester.platformDispatcher.localesTestValue = const [Locale('zh')];

    await tester.pumpWidget(EchoApp(settings: settings));
    await tester.pump(const Duration(milliseconds: 500));
    const restored = {
      'smartEnabled': true,
      'fadeEnabled': true,
      'fadeDurationMs': 5000,
      'playPauseFadeEnabled': false,
    };
    expect(calls.single.arguments, restored);

    await tester.tap(find.bySemanticsLabel('设置'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('播放'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('查看信号路径'), findsOneWidget);
    expect(find.textContaining('智能过渡 · 淡化 5'), findsOneWidget);
    final keep = find.text('保留完整尾奏');
    await tester.ensureVisible(keep);
    await tester.pumpAndSettle();
    await tester.tap(keep);
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls.last.arguments, {...restored, 'keepOutro': true});
    await tester.tap(keep);
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls.last.arguments, restored);

    final smart = find.text('智能过渡');
    await tester.ensureVisible(smart);
    await tester.pump();
    await tester.tap(smart);
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls.map((call) => call.arguments), [
      restored,
      {...restored, 'keepOutro': true},
      restored,
      {...restored, 'smartEnabled': false},
    ]);
    expect((await store.load())['smartTransition'], isFalse);

    final playPauseFade = find.text('播放／暂停渐变');
    await Scrollable.ensureVisible(
      tester.element(playPauseFade),
      alignment: .35,
    );
    await tester.pump();
    await tester.tap(playPauseFade);
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls.last.arguments, {
      ...restored,
      'smartEnabled': false,
      'playPauseFadeEnabled': true,
    });

    await tester.tap(find.text('曲首淡入 / 曲尾淡出'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls.last.arguments, {
      ...restored,
      'smartEnabled': false,
      'fadeEnabled': false,
      'playPauseFadeEnabled': true,
    });
    expect(settings.flag('usbExclusive'), isTrue);
    expect(settings.flag('bitPerfect'), isTrue);
  });

  testWidgets('DSP restores the manual EQ and sends complete effect settings', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    final s = SettingsController(
      initial: {
        'eqOn': true,
        'eqPreset': eqCustom,
        'eq5': 3.5,
        'eqPreamp': -3,
        'balance': -.4,
        'replayGain': '按专辑',
        'headphoneOn': true,
      },
    );
    final binding = PlaybackDspBinding(s, LocalPlayback.device!);
    addTearDown(() {
      binding.dispose();
      s.dispose();
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pump();
    expect(calls.single.method, 'setPlaybackDsp');
    expect(calls.single.arguments, {
      'enabled': true,
      'bitPerfect': true,
      'preampDb': -3.0,
      'gainsDb': [0, 0, 0, 0, 0, 3.5, 0, 0, 0, 0],
      'balance': -.4,
      'headphoneModel': 'Sennheiser HD 600',
      'headphoneProfile': 'autoeq:ee7731c015145e1f08de',
      'replayGain': 'album',
      'limiter': false,
      'limiterCeilingDb': -1.0,
      'compressor': 'off',
      'stereoEffect': 'off',
      'crossfeedAmount': .3,
      'hrtfAmount': 1.0,
    });
    s.setAll({
      'bitPerfect': false,
      'dspLimiter': true,
      'dspLimiterCeiling': -2.0,
      'dspCompressor': 'night',
      'dspStereo': 'crossfeed',
    });
    applyEqPreset(s, '低音增强');
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.length, 2);
    expect(calls.last.arguments['gainsDb'], eqPresets['低音增强']);
    expect(calls.last.arguments['bitPerfect'], false);
    expect(calls.last.arguments['limiter'], true);
    expect(calls.last.arguments['limiterCeilingDb'], -2.0);
    expect(calls.last.arguments['compressor'], 'night');
    expect(calls.last.arguments['stereoEffect'], 'crossfeed');
    resetEqualizer(s);
    applyEqPreset(s, eqCustom);
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.length, 3);
    expect(calls.last.arguments['gainsDb'][5], 3.5);
    expect(calls.last.arguments['preampDb'], 0.0);
    s.set('theme', '深色');
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.length, 3);
    s.set('eqOn', false);
    await tester.pump(const Duration(milliseconds: 80));
    expect(calls.last.arguments['enabled'], false);
  });

  testWidgets(
    'USB output follows the native stream and commands use library IDs',
    (tester) async {
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, listener) {
            sink = listener;
          },
        ),
      );
      final player = PlayerController(playback: LocalPlayback.device!);
      addTearDown(() {
        player.dispose();
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockStreamHandler(events, null);
      });
      await tester.pump();

      const track = Track(
        id: 'cue-2',
        title: 'Track',
        artist: 'Artist',
        album: '',
        duration: Duration(minutes: 1),
        quality: AudioQuality.lossless('FLAC'),
        cover: CoverArt(1),
        indexKey: 'T',
      );
      player.setExclusive(true);
      player.play(track, from: const Duration(seconds: 12));
      await tester.pump();
      expect(calls.map((call) => call.method), ['setExclusive', 'play']);
      expect(calls[1].arguments, {
        'trackId': 'cue-2',
        'trackIds': ['cue-2'],
        'startIndex': 0,
        'positionMs': 12000,
      });
      expect(player.playing, isFalse);

      const state = <String, Object?>{
        'trackId': 'cue-2',
        'title': 'Track',
        'playing': false,
        'buffering': false,
        'positionMs': 12000,
        'durationMs': 60000,
        'speed': 1.0,
        'hasNext': false,
        'hasPrevious': false,
        'exclusive': true,
        'output': 'usbPermissionRequired',
      };
      sink.success(state);
      await tester.pump();
      expect(player.audioOutput, LocalAudioOutput.usbPermissionRequired);
      expect(player.position, const Duration(seconds: 12));
      expect(
        player.nativeState.smartTransitionStage,
        LocalSmartTransitionStage.idle,
      );

      sink.success({
        ...state,
        'playing': true,
        'output': 'usbExclusive',
        'sampleRateHz': 96000,
        'bitDepth': 24,
        'smartTransitionStage': 'bypassed',
        'smartTransitionReason': 'BitPerfect',
      });
      await tester.pump();
      expect(player.playing, isTrue);
      expect(player.audioOutput, LocalAudioOutput.usbExclusive);
      expect(player.nativeState.sampleRateHz, 96000);
      expect(
        player.nativeState.smartTransitionStage,
        LocalSmartTransitionStage.bypassed,
      );
      expect(player.nativeState.smartTransitionReason, 'BitPerfect');
    },
  );
}
