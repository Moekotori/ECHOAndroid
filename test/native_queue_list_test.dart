import 'dart:async';

import 'package:echo_mobile/design/cover_art.dart';
import 'package:echo_mobile/design/press_highlight.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/metro_route.dart';
import 'package:echo_mobile/features/player/native_queue_list.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/player_page.dart';
import 'package:echo_mobile/features/player/queue_row.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('四种随机规则在没有历史时都能回到预告的另一首样例歌', () {
    Track song(String id) => Track(
      id: id,
      title: id,
      artist: 'Artist',
      album: 'Album',
      duration: const Duration(seconds: 60),
      quality: const AudioQuality.lossless('FLAC'),
      cover: const CoverArt(1),
      indexKey: 'A',
    );
    final songs = [song('A'), song('A'), song('B'), song('C')];
    for (final rule in LocalShuffleRule.values) {
      final player = PlayerController(sampleLibrary: songs)
        ..setSampleShuffleRule(rule, rule.recentCount ?? 25)
        ..play(songs.first, queue: songs)
        ..playMode = PlayMode.shuffle;
      try {
        final expected = player.previewTitle(forward: false);
        expect(player.hasPrevious, isTrue);
        expect(expected, isNot('A'));
        player.previous();
        expect(player.track?.title, expected);
        player.next();
        player.previous();
        expect(player.track?.title, expected);
      } finally {
        player.dispose();
      }
    }
  });

  testWidgets('冷启动连续点按发送明确的播放意图，缓冲时可暂停', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    final intents = <bool>[];
    late MockStreamHandlerEventSink sink;
    void publish({bool buffering = false}) => sink.success({
      'trackId': 'a',
      'title': 'Song',
      'queueIndex': 0,
      'queueRevision': 1,
      'playing': false,
      'buffering': buffering,
      'positionMs': 0,
      'durationMs': 1000,
      'speed': 1.0,
      'hasNext': false,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          publish();
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'toggle') intents.add(call.arguments['play'] as bool);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pump();
    player.toggle();
    player.toggle();
    await tester.pump();
    expect(intents, [true, false]);
    publish(buffering: true);
    await tester.pump();
    expect(player.buffering, isTrue);
    player.toggle();
    await tester.pump();
    expect(intents, [true, false, false]);
    expect(player.buffering, isFalse);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('playback buttons cycle through smart radio and ordinary modes', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    Future<void> advanceFrame() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late MockStreamHandlerEventSink sink;
    const state = {
      'trackId': 'seed',
      'title': 'Seed',
      'queueRevision': 12,
      'queueIndex': 0,
      'repeat': 'all',
      'smartRadioSupported': true,
      'playing': false,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 2000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    };
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          sink.success(state);
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      if (call.method == 'setPlayMode') {
        sink.success({
          ...state,
          ...(call.arguments as Map).cast<String, Object?>(),
          'smartRadioStrategy': 'night',
          if (call.arguments['shuffle'] == true)
            'shuffledNext': {
              'id': 'other',
              'title': 'Real next',
              'durationMs': 3000,
            },
        });
      }
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 12,
          'items': [
            {'id': 'seed', 'title': 'Seed', 'durationMs': 2000},
            {
              'id': 'pick',
              'entryId': 'radio-occurrence',
              'title': 'Pick',
              'durationMs': 2000,
              'smartRadioReasons': ['composer'],
            },
          ],
        };
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final options = PlayerOptions(
      player: player,
      targets: const [CastTarget.local],
    );
    final settings = SettingsController();
    addTearDown(() {
      options.dispose();
      settings.dispose();
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: appLocalizationDelegates,
        home: SettingsScope(
          settings: settings,
          child: PlayerScope(
            player: player,
            child: PlayerPage(
              config: PlayerPageConfig(
                options: options,
                lyrics: (_) async => [],
                onOpenLink: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await advanceFrame();
    final l10n = tester.element(find.byType(PlayerPage)).l10n;
    Finder modeButton(PlayMode mode) => find.bySemanticsLabel(
      l10n.playModeSemantics(mode.localizedLabel(l10n)),
    );
    Finder modeChip(PlayMode mode) =>
        find.widgetWithText(PressHighlight, mode.localizedLabel(l10n));
    for (final next in [
      PlayMode.smartRadio,
      PlayMode.sequential,
      PlayMode.shuffle,
      PlayMode.loopOne,
      PlayMode.loopAll,
    ]) {
      await tester.tap(modeButton(player.playMode));
      await advanceFrame();
      expect(player.playMode, next);
      expect(modeButton(next), findsOneWidget);
      expect(player.nativeState.queueRevision, 12);
    }
    expect(
      calls
          .where((call) => call.method == 'setPlayMode')
          .map((call) => call.arguments),
      [
        {'repeat': 'off', 'shuffle': false, 'smartRadio': true},
        {'repeat': 'off', 'shuffle': false},
        {'repeat': 'all', 'shuffle': true},
        {'repeat': 'one', 'shuffle': false},
        {'repeat': 'all', 'shuffle': false},
      ],
    );

    await tester.longPress(modeButton(PlayMode.loopAll));
    await advanceFrame();
    final menuOrder = [
      PlayMode.sequential,
      PlayMode.shuffle,
      PlayMode.loopOne,
      PlayMode.loopAll,
      PlayMode.smartRadio,
    ];
    final rowPositions = menuOrder
        .map((mode) => tester.getTopLeft(modeChip(mode)).dy)
        .toList();
    expect(rowPositions, orderedEquals([...rowPositions]..sort()));
    await tester.tap(find.text(PlayMode.loopOne.localizedLabel(l10n)));
    await advanceFrame();
    expect(player.playMode, PlayMode.loopOne);

    await tester.tap(find.bySemanticsLabel(l10n.playQueue));
    await advanceFrame();
    for (final next in [PlayMode.loopAll, PlayMode.smartRadio]) {
      await tester.tap(modeChip(player.playMode));
      await advanceFrame();
      expect(player.playMode, next);
    }
    expect(find.text('Night'), findsOneWidget);
    expect(find.text('Same composer'), findsOneWidget);
    await tester.tap(find.byTooltip('Pick another track'));
    await advanceFrame();
    expect(
      calls
          .singleWhere((call) => call.method == 'smartRadioFeedback')
          .arguments,
      {
        'index': 1,
        'revision': 12,
        'entryId': 'radio-occurrence',
        'keep': false,
      },
    );
    await tester.longPress(modeChip(PlayMode.smartRadio));
    await advanceFrame();
    await tester.tap(find.text(PlayMode.sequential.localizedLabel(l10n)).last);
    await advanceFrame();
    expect(player.playMode, PlayMode.sequential);
    await tester.tap(modeChip(PlayMode.sequential));
    await advanceFrame();
    expect(find.textContaining('Real next'), findsOneWidget);
    expect(find.text(l10n.upNext), findsNothing);
    expect(player.previewTitle(forward: true), 'Real next');
  });

  testWidgets('随机切歌旋转已验证的下标，重新洗牌仅请求排列，隐藏期间不取队列', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    final reads = <int?>[];
    var order = [0, 1, 2, 3];
    var revision = 1;
    final gate = Completer<void>();
    final visible = ValueNotifier(true);
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'queueSnapshot') return null;
      final known = (call.arguments as Map?)?['knownRevision'] as int?;
      reads.add(known);
      if (known != null) await gate.future;
      return {
        'revision': 9,
        'shuffleRevision': revision,
        'shuffleOrder': order,
        if (known == null)
          'items': [
            for (final i in [0, 1, 2, 3])
              {'id': 'duplicate', 'title': 'Occurrence $i', 'durationMs': 1000},
          ],
      };
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      visible.dispose();
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    Future<void> change(int current, int next, {int sleep = 0}) async {
      sink.success({
        'trackId': 'duplicate',
        'queueRevision': 9,
        'queueIndex': current,
        'repeat': 'all',
        'playing': false,
        'buffering': false,
        'positionMs': 0,
        'durationMs': 1000,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': true,
        'exclusive': false,
        'output': 'system',
        'shuffle': true,
        'sleepTimerMinutes': sleep,
        'shuffleRevision': revision,
        'shuffledNextIndex': next,
        'shuffledNext': {'id': 'duplicate', 'durationMs': 1000},
      });
      await tester.pump();
      await tester.pumpAndSettle();
    }

    await tester.pump();
    await change(0, 1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, on, child) => TickerMode(enabled: on, child: child!),
            child: NativeQueueList(player: player),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    List<String> titles() => tester
        .widgetList<QueueRow>(find.byType(QueueRow))
        .map((row) => row.title)
        .toList();
    await change(1, 2);
    expect(titles(), [
      'Occurrence 1',
      'Occurrence 2',
      'Occurrence 3',
      'Occurrence 0',
    ]);
    expect(reads, [null]);
    // 相同当前、下一首，只有后面的顺序改变。
    order = [1, 2, 0, 3];
    revision++;
    await change(1, 2);
    await change(1, 2, sleep: 10);
    expect(reads, [null, 9]);
    gate.complete();
    await tester.pumpAndSettle();
    expect(titles(), [
      'Occurrence 1',
      'Occurrence 2',
      'Occurrence 0',
      'Occurrence 3',
    ]);
    visible.value = false;
    await tester.pump();
    revision++;
    order = [3, 0, 1, 2];
    await change(3, 0);
    expect(reads, [null, 9]);
    visible.value = true;
    await tester.pumpAndSettle();
    expect(reads, [null, 9, 9]);
    expect(titles().first, 'Occurrence 3');
    // 同版本的下一首不符合缓存时仍向宿主核对。
    order = [3, 2, 1, 0];
    await change(3, 2);
    expect(reads, [null, 9, 9, 9]);
    expect(titles()[1], 'Occurrence 2');
    await change(0, 3);
    expect(titles().first, 'Occurrence 0');
    expect(reads, hasLength(4));
  });

  testWidgets('暂停后删除随机下一首，等待新快照时不滚向原始下标', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    var revision = 1;
    final replacement = Completer<void>();
    var readInterrupted = false;
    var removes = 0;
    var orderReady = true;
    final ids = List.generate(60, (i) => i);
    var active = 40;
    var next = 41;
    void publish() {
      sink.success({
        'trackId': '$active',
        'queueIndex': ids.indexOf(active),
        'queueRevision': revision,
        'shuffle': true,
        'shuffleRevision': revision,
        'shuffledNextIndex': ids.indexOf(next),
        'repeat': 'all',
        'playing': false,
        'buffering': false,
        'positionMs': 0,
        'durationMs': 1000,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': true,
        'exclusive': false,
        'output': 'system',
      });
    }

    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          publish();
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'editQueue') {
        expect(call.arguments['index'], 41);
        removes++;
        ids.removeAt(41);
        next = 42;
        orderReady = false;
        revision++;
        publish();
      }
      if (call.method != 'queueSnapshot') return null;
      if (revision > 1) await replacement.future;
      if (revision == 2 && !readInterrupted) {
        readInterrupted = true;
        throw PlatformException(code: 'queueChanged');
      }
      return {
        'revision': revision,
        'shuffleRevision': revision,
        if (orderReady) 'shuffleOrder': List.generate(ids.length, (i) => i),
        'items': [
          for (final i in ids)
            {
              'id': '$i',
              'entryId': 'row-$i',
              'title': 'Song $i',
              'durationMs': 1000,
            },
        ],
      };
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
    final current = find.text('Song 40');
    final y = tester.getCenter(current).dy;
    await tester.drag(find.text('Song 41'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(revision, 2);
    expect(tester.getCenter(current).dy, closeTo(y, 1));
    replacement.complete();
    await tester.pumpAndSettle();
    expect(readInterrupted, isTrue);
    expect(removes, 1);
    // The playlist edit is acknowledged before the replacement permutation.
    expect(tester.getCenter(current).dy, closeTo(y, 1));
    expect(find.text('Song 41'), findsNothing);
    expect(find.text('Song 42').hitTestable(), findsOneWidget);
    ids.insert(41, 100);
    next = 100;
    revision++;
    publish();
    await tester.pumpAndSettle();
    expect(tester.getCenter(current).dy, closeTo(y, 1));
    expect(
      tester.getTopLeft(find.text('Song 100')).dy,
      lessThan(tester.getTopLeft(find.text('Song 42')).dy),
    );
    // The track changes before the replacement order is published.
    active = 100;
    next = 57;
    publish();
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Song 100')).dy, closeTo(y, 1));
    expect(
      tester
          .widgetList<QueueRow>(find.byType(QueueRow))
          .take(2)
          .map((row) => row.title),
      ['Song 100', 'Song 57'],
    );
    active = 40;
    next = 100;
    orderReady = true;
    revision++;
    publish();
    await tester.pumpAndSettle();
    expect(tester.getCenter(current).dy, closeTo(y, 1));
    expect(find.text('Song 42').hitTestable(), findsOneWidget);
  });

  testWidgets('地铁下一站跟随同一队列版本的随机补歌，不重读全表', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    late MockStreamHandlerEventSink sink;
    var reads = 0;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method != 'queueSnapshot') return null;
      reads++;
      return {
        'revision': 7,
        'items': [
          {'id': 'a', 'title': 'A', 'durationMs': 1000},
        ],
      };
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final route = MetroRouteSource(player);
    addTearDown(() {
      route.dispose();
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pump();
    for (final next in ['b', null, 'c']) {
      sink.success({
        'trackId': 'a',
        'title': 'A',
        'queueIndex': 0,
        'queueRevision': 7,
        'repeat': 'all',
        'shuffle': true,
        if (next != null)
          'shuffledNext': {'id': next, 'title': next, 'durationMs': 1000},
        'playing': false,
        'buffering': false,
        'positionMs': 0,
        'durationMs': 1000,
        'speed': 1.0,
        'hasNext': true,
        'hasPrevious': true,
        'exclusive': false,
        'output': 'system',
      });
      await tester.pumpAndSettle();
      expect(route.trip?.next?.id, next);
    }
    expect(reads, 1);
  });

  testWidgets('随机顺序跟随原生下一首，重复曲目按原队列下标点播和移除', (tester) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    final edits = <MethodCall>[];
    late MockStreamHandlerEventSink sink;
    const base = {
      'trackId': 'a',
      'queueRevision': 7,
      'queueIndex': 1,
      'repeat': 'all',
      'playing': false,
      'buffering': false,
      'positionMs': 0,
      'durationMs': 1000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': true,
      'exclusive': false,
      'output': 'system',
    };
    var order = [0, 2, 1];
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          sink = listener;
          sink.success(base);
        },
      ),
    );
    messenger.setMockMethodCallHandler(methods, (call) async {
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 7,
          'shuffleOrder': order,
          'items': [
            {'id': 'a', 'title': 'First A', 'durationMs': 1000},
            {'id': 'a', 'title': 'Second A', 'durationMs': 1000},
            {'id': 'b', 'title': 'Third B', 'durationMs': 1000},
          ],
        };
      }
      if (call.method == 'editQueue') edits.add(call);
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
    List<String> titles() => tester
        .widgetList<QueueRow>(find.byType(QueueRow))
        .map((row) => row.title)
        .toList();
    expect(titles(), ['First A', 'Second A', 'Third B']);
    void shuffle(int next, String id) => sink.success({
      ...base,
      'shuffle': true,
      'shuffledNextIndex': next,
      'shuffledNext': {'id': id, 'durationMs': 1000},
    });
    shuffle(0, 'a');
    await tester.pumpAndSettle();
    expect(titles(), ['Second A', 'First A', 'Third B']);
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    await tester.tap(find.text('First A'));
    await tester.pumpAndSettle();
    expect(edits.single.arguments, {
      'action': 'play',
      'revision': 7,
      'index': 0,
    });
    order = [1, 2, 0];
    shuffle(2, 'b');
    await tester.pumpAndSettle();
    expect(titles(), ['Second A', 'Third B', 'First A']);
    await tester.drag(find.text('Third B'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(edits.last.arguments, {
      'action': 'remove',
      'revision': 7,
      'index': 2,
    });
    sink.success(base);
    await tester.pumpAndSettle();
    expect(titles(), ['First A', 'Second A', 'Third B']);
  });

  testWidgets('tapping a duplicate in the native queue seeks its occurrence', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final commands = <MethodCall>[];
    var revision = 7;
    var failRead = false;
    late MockStreamHandlerEventSink eventSink;
    messenger.setMockMethodCallHandler(methods, (call) async {
      commands.add(call);
      if (call.method == 'queueSnapshot') {
        if (failRead) throw PlatformException(code: 'unavailable');
        return {
          'revision': revision,
          'items': [
            {'id': 'a', 'title': 'First A', 'durationMs': 1000},
            {
              'id': 'a',
              'title': 'Second A',
              'nextUp': revision > 7,
              'durationMs': 1000,
            },
            {'id': 'b', 'title': 'Track B', 'durationMs': 2000},
          ],
        };
      }
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          eventSink = sink;
          sink.success({
            'trackId': 'a',
            'queueRevision': 7,
            'queueIndex': 0,
            'playing': false,
            'buffering': false,
            'positionMs': 100,
            'durationMs': 1000,
            'speed': 1.0,
            'hasNext': true,
            'hasPrevious': false,
            'exclusive': false,
            'output': 'system',
          });
        },
      ),
    );
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: NativeQueueList(player: player)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'second');
    await tester.pump();
    expect(find.text('First A'), findsNothing);
    await tester.tap(find.text('Second A'));
    await tester.pumpAndSettle();
    final edit = commands.singleWhere((call) => call.method == 'editQueue');
    expect(edit.arguments, {'action': 'play', 'revision': 7, 'index': 1});
    expect(commands.where((call) => call.method == 'play'), isEmpty);
    expect(find.text('Track B'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('Track B'), findsOneWidget);

    failRead = true;
    revision++;
    eventSink.success({
      'trackId': 'a',
      'queueRevision': revision,
      'queueIndex': 0,
      'playing': false,
      'buffering': false,
      'positionMs': 100,
      'durationMs': 1000,
      'speed': 1.0,
      'hasNext': true,
      'hasPrevious': false,
      'exclusive': false,
      'output': 'system',
    });
    await tester.pumpAndSettle();
    expect(
      tester.widget<QueueRow>(find.widgetWithText(QueueRow, 'Track B')).onTap,
      isNull,
    );
    failRead = false;
    final retry = find.byWidgetPredicate(
      (widget) => widget is TextButton && widget.onPressed != null,
    );
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(
      tester.widget<QueueRow>(find.widgetWithText(QueueRow, 'Track B')).onTap,
      isNotNull,
    );
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(1));

    // 移除先把这一行收起，收完才向原生提交，且只提交一次。
    await tester.drag(find.text('Track B'), const Offset(-500, 0));
    await tester.pump();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(1));
    await tester.pumpAndSettle();
    final remove = commands.where((call) => call.method == 'editQueue').last;
    expect(remove.arguments, {
      'action': 'remove',
      'revision': revision,
      'index': 2,
    });
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(2));

    // 左滑：滑走后收起、提交一次；正在播放的那行滑不动。
    await tester.drag(find.text('First A'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(2));
    await tester.drag(find.text('Second A'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(commands.where((call) => call.method == 'editQueue'), hasLength(3));
    expect(
      commands.where((call) => call.method == 'editQueue').last.arguments,
      {'action': 'remove', 'revision': revision, 'index': 1},
    );
    // 快照没变（移除未生效）时，滑出去的行回到原位。
    expect(find.text('Second A'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Second A')).dx,
      tester.getTopLeft(find.text('Track B')).dx,
    );
  });
}
