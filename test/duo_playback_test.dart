import 'dart:async';

import 'package:echo_mobile/features/duo/deck_controller.dart';
import 'package:echo_mobile/features/duo/duo_console.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _methods = MethodChannel('app.echo.platform/playback');
const _events = EventChannel('app.echo.platform/playback/state');
const _lower = BasicMessageChannel<Object?>(
  'test/duo_lower',
  StandardMessageCodec(),
);
const _tracks = [
  {'id': 'a', 'title': 'First', 'artist': 'One', 'durationMs': 120000},
  {'id': 'b', 'title': 'Second', 'artist': 'Two', 'durationMs': 120000},
  {'id': 'a', 'title': 'Again', 'artist': 'One', 'durationMs': 120000},
];
const _state = {
  'trackId': 'a',
  'title': 'Again',
  'queueRevision': 7,
  'queueIndex': 2,
  'playing': false,
  'buffering': false,
  'positionMs': 8000,
  'durationMs': 120000,
  'speed': 1.0,
  'hasNext': true,
  'hasPrevious': true,
  'exclusive': false,
  'output': 'system',
};
const _snapshot = {
  'engineId': 1,
  'type': 'queueSnapshot',
  'revision': 7,
  'currentIndex': 2,
  'items': _tracks,
};
const _anchor = {
  ..._state,
  'type': 'playback',
  'engineId': 1,
  'revision': 7,
  'currentIndex': 2,
  'hasTrack': true,
  'canSeek': true,
  'seq': 1,
};

Future<Object?> _incoming(WidgetTester tester, Map data) async {
  final result = Completer<Object?>();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    duoBridge.name,
    duoBridge.codec.encodeMessage(data),
    (reply) => result.complete(duoBridge.codec.decodeMessage(reply)),
  );
  return result.future;
}

Future<void> _press(
  DeckController deck,
  String key, {
  int repeat = 0,
  int engine = 1,
}) async {
  for (final phase in ['down', ...List.filled(repeat, 'repeat'), 'up']) {
    await deck.receive({
      'type': 'key',
      'key': key,
      'phase': phase,
      'engineId': engine,
    });
  }
}

void main() {
  test('clock interpolates only while running and clamps at track end', () {
    final running = DeckAnchor.fromMap({
      ..._anchor,
      'speed': 1.5,
      'playing': true,
    });
    expect(running.at(500), 8750);
    expect(running.at(90000), 120000);
    expect(DeckAnchor.fromMap(_anchor).at(10000), 8000);
    expect(
      DeckAnchor.fromMap({
        ..._anchor,
        'playing': true,
        'buffering': true,
      }).at(3000),
      8000,
    );
  });

  testWidgets('X waits for both ACK and stable native intent, not repeats', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    final deck = host.deck;
    host.holdToggle = true;
    final seq = deck.anchor.value!.seq;
    await _press(deck, 'X', repeat: 2);
    await tester.pump();
    expect(deck.togglePending, isTrue);
    expect(deck.effectivePlaying, isTrue);
    expect(
      await deck.receive({..._anchor, 'seq': seq, 'playing': true}),
      isFalse,
    );
    host.sink.success({..._state, 'buffering': true});
    await tester.pump();
    expect(host.toDeck.last, containsPair('playIntent', true));
    expect(deck.anchor.value!.moving, isFalse);
    expect(deck.anchor.value!.at(600), 8000);
    await tester.pump(const Duration(milliseconds: 600));
    await _press(deck, 'X');
    deck.transport('toggle');
    expect(deck.togglePending, isTrue);
    expect(host.actions.single.method, 'toggle');
    host.toggleReplies.single.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(deck.togglePending, isNull);
    expect(deck.effectivePlaying, isTrue);
    host.holdToggle = false;
    await _press(deck, 'X');
    await tester.pump();
    expect(deck.togglePending, isFalse);
    expect(deck.effectivePlaying, isFalse);
    expect(host.actions.where((call) => call.method == 'toggle'), hasLength(2));
    host.sink.success(_state);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(deck.togglePending, isNull);
    expect(deck.effectivePlaying, isFalse);
    host.close();
  });

  testWidgets('X command failure restores playback and permits retry', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    host.failToggle = true;
    await _press(host.deck, 'X');
    await tester.pump();
    expect(host.deck.togglePending, isNull);
    expect(host.deck.effectivePlaying, isFalse);
    expect(host.deck.notice, isNotNull);
    host.failToggle = false;
    await _press(host.deck, 'X');
    await tester.pump();
    expect(host.deck.togglePending, isTrue);
    host.sink.success({..._state, 'playing': true});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(host.deck.togglePending, isNull);
    expect(host.deck.effectivePlaying, isTrue);
    expect(host.actions, hasLength(2));
    host.close();
  });

  testWidgets(
    'ACK without a matching state times out without retrying toggle',
    (tester) async {
      final host = await _Host.open(tester);
      await _press(host.deck, 'X');
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(host.deck.effectivePlaying, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(host.deck.effectivePlaying, isFalse);
      expect(host.deck.togglePending, isNull);
      expect(host.deck.notice, DeckNotice.toggleTimeout);
      expect(host.actions.single.method, 'toggle');
      await _press(host.deck, 'X');
      await tester.pump();
      expect(host.actions, hasLength(2));
      host.close();
    },
  );

  testWidgets('switching tracks and rebuilding B discard unconfirmed X', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    await _press(host.deck, 'X');
    await _press(host.deck, 'L1');
    await tester.pump();
    expect(host.actions.map((c) => c.method), ['toggle', 'previous']);
    host.sink.success({
      ..._state,
      'trackId': 'b',
      'title': 'Second',
      'queueIndex': 1,
    });
    await tester.pump();
    expect(host.deck.togglePending, isNull);
    expect(host.deck.effectivePlaying, isFalse);
    await _press(host.deck, 'X');
    await tester.pump();
    expect(host.deck.togglePending, isTrue);
    await _incoming(tester, {
      'type': 'detached',
      'engineId': 1,
      'reason': 'background',
    });
    await host.reconnect(2);
    expect(host.deck.togglePending, isNull);
    expect(
      await host.deck.receive({..._anchor, 'seq': 500, 'playing': true}),
      isFalse,
    );
    await _press(host.deck, 'X', engine: 2);
    await tester.pump();
    expect(host.actions.where((c) => c.method == 'toggle'), hasLength(3));
    expect(host.deck.togglePending, isTrue);
    host.close();
  });

  test(
    'queue current indices never silently clamp invalid entries to row zero',
    () {
      for (final index in <int?>[
        null,
        -1,
        _tracks.length,
        _tracks.length + 1,
      ]) {
        final queue = DeckQueue.fromMap({
          'revision': 7,
          'currentIndex': index,
          'items': _tracks,
        });
        expect(queue.hasValidCurrent, isFalse);
        expect(queue.initialSelection, -1);
      }
      expect(DeckQueue.fromMap(_snapshot).initialSelection, 2);
    },
  );

  testWidgets(
    'gamepad → B → A → native: one command, exact occurrence, seek and cancel',
    (tester) async {
      final host = await _Host.open(tester);
      final deck = host.deck;
      expect(deck.synced, isTrue);
      expect(deck.selected, 2);
      await _press(deck, 'up');
      expect(deck.selected, 1);
      expect(deck.queue!.current, 2);
      await _press(deck, 'B');
      expect(deck.selected, 2);
      await _press(deck, 'Y');
      expect(host.actions, isEmpty);
      await _press(deck, 'A', repeat: 2);
      await tester.pump();
      expect(host.actions.single.method, 'editQueue');
      expect(host.actions.single.arguments, {
        'action': 'play',
        'revision': 7,
        'index': 2,
      });
      await _press(deck, 'up', repeat: 1);
      expect(deck.selected, 0);
      await _press(deck, 'down');
      expect(deck.selected, 1);
      await _press(deck, 'X', repeat: 2);
      await _press(deck, 'L1');
      await _press(deck, 'R1');
      await _press(deck, 'right', repeat: 1);
      await _press(deck, 'left');
      await tester.pump();
      expect(host.actions.map((c) => c.method), [
        'editQueue',
        'toggle',
        'previous',
        'next',
        'seek',
        'seek',
        'seek',
      ]);
      expect(host.actions.skip(4).map((c) => c.arguments['positionMs']), [
        13000,
        18000,
        13000,
      ]);
      deck.beginDrag(90000);
      host.sink.success({..._state, 'positionMs': 15000});
      await tester.pump();
      expect(deck.scrub, 90000);
      await _press(deck, 'B');
      deck.commitDrag();
      expect(deck.scrub, isNull);
      expect(host.actions.length, 7);
      deck.beginDrag(250000);
      deck.commitDrag();
      await tester.pump();
      expect(host.actions.last.arguments['positionMs'], 120000);
      expect(host.visible, [true]);
      expect(host.failures, 0);
      host.close();
    },
  );

  testWidgets(
    'old versions, wrong rows, repeated requests and old engines do not play',
    (tester) async {
      final host = await _Host.open(tester);
      var request = 0;
      for (final invalid in [
        {'queueRevision': 6},
        {'index': -1},
        {'index': 3},
        {'trackId': 'other'},
      ]) {
        final reply = await _incoming(tester, {
          'type': 'command',
          'action': 'playQueueItem',
          'engineId': 1,
          'requestId': ++request,
          'queueRevision': 7,
          'trackId': 'a',
          'index': 2,
          ...invalid,
        });
        expect(reply, containsPair('error', 'queueChanged'));
        await tester.pump();
      }
      final toggle = {
        'type': 'command',
        'engineId': 1,
        'requestId': request,
        'action': 'toggle',
      };
      expect(await _incoming(tester, toggle), containsPair('error', 'stale'));
      expect(host.actions, isEmpty);
      await _incoming(tester, {
        'type': 'detached',
        'engineId': 1,
        'reason': 'background',
      });
      expect(host.session.active, isFalse);
      expect(
        await _incoming(tester, {...toggle, 'requestId': 8}),
        containsPair('error', 'stale'),
      );
      await host.reconnect(2);
      expect(host.visible, [true, false, true]);
      expect(host.deck.synced, isTrue);
      expect(
        await _incoming(tester, {'type': 'ready', 'engineId': 1}),
        isFalse,
      );
      expect(
        await _incoming(tester, {
          'type': 'detached',
          'engineId': 1,
          'reason': 'exit',
        }),
        isFalse,
      );
      expect(host.visible, [true, false, true]);
      expect(
        await _incoming(tester, {...toggle, 'requestId': 9}),
        containsPair('error', 'stale'),
      );
      expect(
        await _incoming(tester, {...toggle, 'engineId': 2, 'requestId': 1}),
        containsPair('ok', true),
      );
      expect(host.actions.single.method, 'toggle');
      host.local.value = false;
      await tester.pump();
      expect(host.visible.last, false);
      expect(host.session.available, isFalse);
      expect(host.toDeck.last['type'], 'exit');
      host.close();
    },
  );

  testWidgets(
    'queue replacement cancels old drag; stale anchors and early keys cannot seek',
    (tester) async {
      final host = await _Host.open(tester);
      final deck = host.deck;
      deck.beginDrag(36000);
      host.revision = 8;
      host.sink.success({
        ..._state,
        'trackId': 'b',
        'title': 'Second',
        'queueIndex': 1,
        'queueRevision': 8,
      });
      await tester.pump();
      expect(deck.selected, 1);
      expect(deck.scrub, isNull);
      deck.drag(85000);
      deck.commitDrag();
      await tester.pump();
      expect(host.actions, isEmpty);
      expect(await deck.receive(_anchor), isFalse);
      expect(
        await deck.receive({..._anchor, 'engineId': 999, 'seq': 500}),
        isFalse,
      );
      expect(deck.anchor.value!.revision, 8);
      await deck.receive({..._anchor, 'seq': 600, 'revision': 9});
      expect(deck.synced, isFalse);
      await _press(deck, 'A');
      await _press(deck, 'left');
      expect(host.actions, isEmpty);
      host.close();
    },
  );

  testWidgets('track changes reuse the queue and reject stale index updates', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    final before = host.deck.queue!.tracks;
    host.sink.success({
      ..._state,
      'trackId': 'b',
      'title': 'Second',
      'queueIndex': 1,
    });
    await tester.pump();
    expect(host.deck.synced, isTrue);
    expect(host.deck.selected, 1);
    expect(host.deck.queue!.tracks, same(before));
    expect(
      host.toDeck.where((m) => m['type'] == 'queueSnapshot'),
      hasLength(1),
    );
    expect(
      await host.deck.receive({
        'type': 'queueIndex',
        'engineId': 1,
        'revision': 6,
        'currentIndex': 0,
      }),
      isFalse,
    );
    expect(host.deck.queue!.current, 1);
    host.close();
  });

  testWidgets(
    '2Hz updates stop on pause and detach, reattach resends the full queue',
    (tester) async {
      final host = await _Host.open(tester);
      int count(String type) =>
          host.toDeck.where((m) => m['type'] == type).length;
      host.sink.success({..._state, 'playing': true});
      await tester.pump();
      final first = count('playback');
      await tester.pump(const Duration(seconds: 2));
      expect(count('playback') - first, 4);
      expect(count('queueSnapshot'), 1);
      host.sink.success(_state);
      await tester.pump();
      final paused = count('playback');
      await tester.pump(const Duration(seconds: 1));
      expect(count('playback'), paused);
      await _incoming(tester, {
        'type': 'detached',
        'engineId': 1,
        'reason': 'removed',
      });
      host.sink.success({..._state, 'playing': true});
      await tester.pump(const Duration(seconds: 2));
      expect(count('playback'), paused);
      await host.reconnect(2);
      expect(count('queueSnapshot'), 2);
      expect(host.deck.anchor.value!.playing, isTrue);
      host.close();
    },
  );

  testWidgets('640x480: touch queue, transport, scrub, empty, retry and exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messages = <Map>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final data = raw as Map;
      messages.add(data);
      if (data['type'] == 'ready') return 1;
      return {'ok': true, 'requestId': data['requestId']};
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null),
    );
    await tester.pumpWidget(const DuoConsole());
    await tester.pump();
    expect(messages.single['proto'], 3);
    await _incoming(tester, {'type': 'locale', 'engineId': 1, 'tag': 'zh'});
    await _incoming(tester, _snapshot);
    await _incoming(tester, _anchor);
    await tester.pumpAndSettle();
    expect(find.text('3 首'), findsOneWidget);
    await tester.tap(find.text('Second'));
    await tester.pump();
    expect(messages.last, containsPair('action', 'playQueueItem'));
    expect(messages.last['index'], 1);
    expect(messages.last['trackId'], 'b');
    for (final name in ['上一首', '播放', '下一首']) {
      await tester.tap(find.byTooltip(name));
      await tester.pump();
    }
    expect(messages.skip(2).map((m) => m['action']), [
      'previous',
      'toggle',
      'next',
    ]);
    final slider = find.byType(Slider);
    final before = tester.widget<Slider>(slider).value;
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(48, 0));
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(messages.where((m) => m['action'] == 'seek'), isEmpty);
    expect(tester.widget<Slider>(slider).value, before);
    await tester.drag(slider, const Offset(72, 0));
    await tester.pumpAndSettle();
    expect(messages.last['action'], 'seek');
    expect(messages.where((m) => m['action'] == 'seek'), hasLength(1));
    await _incoming(tester, {'type': 'queueError', 'engineId': 1});
    await tester.pump();
    await tester.tap(find.textContaining('点此重试'));
    await tester.pump();
    expect(messages.last['type'], 'refresh');
    await _incoming(tester, {
      ..._snapshot,
      'items': [],
      'currentIndex': null,
      'revision': 8,
    });
    await _incoming(tester, {
      ..._anchor,
      'seq': 2,
      'currentIndex': null,
      'hasTrack': false,
      'revision': 8,
    });
    await tester.pumpAndSettle();
    expect(find.text('队列为空'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    await tester.tap(find.text('退出双屏'));
    await tester.pump();
    expect(messages.last['type'], 'exit');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}

class _Host {
  _Host(this.tester);
  final WidgetTester tester;
  final local = ValueNotifier(true);
  final visible = <bool>[];
  final actions = <MethodCall>[];
  final toDeck = <Map>[];
  late DuoSession session;
  late PlayerController player;
  late MockStreamHandlerEventSink sink;
  late DeckController deck;
  int revision = 7;
  int failures = 0;
  bool holdToggle = false, failToggle = false;
  bool _closed = false;
  final toggleReplies = <Completer<void>>[];
  int id = 1;

  static Future<_Host> open(WidgetTester tester) async {
    final host = _Host(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockStreamHandler(_events, null);
      messenger.setMockMethodCallHandler(_methods, null);
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
      messenger.setMockDecodedMessageHandler<Object?>(_lower, null);
    });
    messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          host.sink = listener;
          listener.success(_state);
        },
      ),
    );
    messenger.setMockMethodCallHandler(_methods, (call) async {
      if (call.method == 'queueSnapshot') {
        return {'revision': host.revision, 'items': _tracks};
      }
      host.actions.add(call);
      if (call.method == 'toggle' && host.failToggle) {
        throw PlatformException(code: 'unavailable');
      }
      if (call.method == 'toggle' && host.holdToggle) {
        final reply = Completer<void>();
        host.toggleReplies.add(reply);
        await reply.future;
      }
      return null;
    });
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final data = raw as Map;
      if (data['type'] == 'status') return {'available': true};
      if (data['type'] == 'start') return true;
      host.toDeck.add(data);
      if (data['type'] == 'exit') return true;
      return host.deck.receive(data);
    });
    messenger.setMockDecodedMessageHandler<Object?>(_lower, (raw) async {
      final data = raw as Map;
      if (data['type'] == 'ready') return host.id;
      return _incoming(tester, data);
    });
    host.player = PlayerController(playback: LocalPlayback.device!);
    host.session = DuoSession(
      player: host.player,
      playback: LocalPlayback.device!,
      output: host.local,
      isLocal: () => host.local.value,
      onDisplay: host.visible.add,
      onFailure: () => host.failures++,
      outputInfo: () => null,
      signalPath: () => null,
      l10n: () => null,
    );
    host.deck = DeckController(channel: _lower);
    addTearDown(host.close);
    await tester.pump();
    expect(host.session.available, isTrue);
    await host.session.start();
    expect(host.session.active, isFalse);
    await host.reconnect(1);
    return host;
  }

  Future<void> reconnect(int generation) async {
    if (generation != id) {
      deck.dispose();
      deck = DeckController(channel: _lower);
      id = generation;
    }
    await deck.connect();
    expect(await _incoming(tester, {'type': 'ready', 'engineId': id}), true);
    await tester.pump();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final reply in toggleReplies) {
      if (!reply.isCompleted) reply.complete();
    }
    session.dispose();
    deck.dispose();
    player.dispose();
    local.dispose();
  }
}
