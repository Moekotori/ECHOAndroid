import 'dart:async';
import 'dart:convert';

import 'package:echo_mobile/features/duo/deck_controller.dart';
import 'package:echo_mobile/features/duo/deck_library.dart';
import 'package:echo_mobile/features/duo/duo_console.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/duo_upper_link.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _methods = MethodChannel('app.echo.platform/playback');
const _events = EventChannel('app.echo.platform/playback/state');
const _library = MethodChannel('app.echo.platform/library');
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

/// Rows as the native library plugin answers them. `displayDeviceTrack` needs
/// a file name (or MIME type) to name the codec.
const _albumRows = [
  {
    'id': 't1',
    'title': 'One',
    'artist': 'One',
    'durationMs': 120000,
    'clipStartMs': 0,
    'clipEndMs': 120000,
    'album': 'Alpha',
    'albumId': 'al1',
    'fileName': '01 One.flac',
    'trackNumber': 1,
    'discNumber': 1,
    'hasArtwork': true,
  },
  {
    'id': 't2',
    'title': 'Two',
    'artist': 'Two',
    'durationMs': 130000,
    'clipStartMs': 0,
    'clipEndMs': 130000,
    'album': 'Alpha',
    'albumId': 'al1',
    'fileName': '02 Two.flac',
    'trackNumber': 2,
    'discNumber': 1,
  },
  {
    'id': 't3',
    'title': 'Three',
    'artist': 'Three',
    'durationMs': 140000,
    'clipStartMs': 0,
    'clipEndMs': 140000,
    'album': 'Alpha',
    'albumId': 'al1',
    'fileName': '03 Three.flac',
    'trackNumber': 3,
    'discNumber': 1,
  },
];
const _alphaLead = {
  'id': 't1',
  'title': 'One',
  'artist': 'One',
  'durationMs': 120000,
  'clipStartMs': 0,
  'clipEndMs': 120000,
  'hasArtwork': true,
};
const _libAlbums = [
  {
    'id': 'al1',
    'title': 'Alpha',
    'albumArtist': 'One',
    'trackCount': 3,
    'durationMs': 390000,
    'year': 2020,
    'lead': _alphaLead,
  },
  {
    'id': 'al2',
    'title': 'Beta',
    'albumArtist': 'Two',
    'trackCount': 1,
    'durationMs': 90000,
    'lead': {
      'id': 't9',
      'title': 'Nine',
      'artist': 'Two',
      'durationMs': 90000,
      'clipStartMs': 0,
      'clipEndMs': 90000,
    },
  },
];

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
      // M2: Y opens the library over the queue; Y again closes it back.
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

  testWidgets('library reads answer pages, covers with an LRU hit', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    final calls = <MethodCall>[];
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    host.library = (call) async {
      calls.add(call);
      switch (call.method) {
        case 'albums':
          return {'albums': _libAlbums, 'totalCount': 5, 'nextOffset': 2};
        case 'albumTracks':
          return _albumRows;
        case 'artwork':
          return bytes;
      }
      throw MissingPluginException();
    };
    final albums =
        await _incoming(tester, {
              'type': 'query',
              'what': 'libraryAlbums',
              'engineId': 1,
              'requestId': 10,
              'offset': 0,
              'limit': 60,
            })
            as Map;
    expect(albums, containsPair('ok', true));
    expect(calls.single.arguments, {
      'query': '',
      'sort': 'album',
      'descending': false,
      'offset': 0,
      'limit': 60,
    });
    final rows = (albums['data'] as Map)['items'] as List;
    expect(rows, hasLength(2));
    expect(rows[0], {
      'id': 'al1',
      'title': 'Alpha',
      'artist': 'One',
      'year': 2020,
      'trackCount': 3,
      'coverId': 't1',
    });
    // No artwork on the lead: no coverId, and no year without a tag.
    expect(rows[1], {
      'id': 'al2',
      'title': 'Beta',
      'artist': 'Two',
      'trackCount': 1,
    });

    final albumSongs =
        await _incoming(tester, {
              'type': 'query',
              'what': 'libraryAlbumTracks',
              'engineId': 1,
              'requestId': 12,
              'albumId': 'al1',
            })
            as Map;
    final albumData = albumSongs['data'] as Map;
    expect(albumData, containsPair('total', 3));
    expect((albumData['items'] as List)[0], containsPair('trackNumber', 1));

    final first =
        await _incoming(tester, {
              'type': 'query',
              'what': 'libraryArtwork',
              'engineId': 1,
              'requestId': 13,
              'trackId': 't1',
              'size': 128,
            })
            as Map;
    final second =
        await _incoming(tester, {
              'type': 'query',
              'what': 'libraryArtwork',
              'engineId': 1,
              'requestId': 14,
              'trackId': 't1',
              'size': 128,
            })
            as Map;
    expect(first['data'], {'bytes': bytes});
    expect(second['data'], {'bytes': bytes});
    expect(calls.where((c) => c.method == 'artwork'), hasLength(1));

    // A stale engine, a replayed request and a non-local session all refuse.
    expect(
      await _incoming(tester, {
        'type': 'query',
        'what': 'libraryAlbums',
        'engineId': 2,
        'requestId': 15,
      }),
      containsPair('error', 'stale'),
    );
    expect(
      await _incoming(tester, {
        'type': 'query',
        'what': 'libraryAlbums',
        'engineId': 1,
        'requestId': 10,
      }),
      containsPair('error', 'stale'),
    );
    host.local.value = false;
    await tester.pump();
    expect(
      await _incoming(tester, {
        'type': 'query',
        'what': 'libraryAlbums',
        'engineId': 1,
        'requestId': 16,
      }),
      containsPair('error', 'stale'),
    );
    host.close();
  });

  for (final change in ['output change', 'deck replacement', 'timeout']) {
    testWidgets('a pending album pick is discarded after $change', (
      tester,
    ) async {
      final host = await _Host.open(tester);
      final read = Completer<void>();
      var started = false;
      host.library = (call) async {
        if (call.method != 'albumTracks') throw MissingPluginException();
        started = true;
        await read.future;
        return _albumRows;
      };
      final response = _incoming(tester, {
        'type': 'command',
        'action': 'playLibrary',
        'kind': 'album',
        'albumId': 'al1',
        'trackId': 't2',
        'engineId': 1,
        'requestId': 20,
      });
      await tester.pump();
      expect(started, isTrue);
      if (change == 'timeout') {
        await tester.pump(const Duration(seconds: 6));
      } else if (change == 'deck replacement') {
        await host.reconnect(2);
      } else {
        host.local.value = false;
        await tester.pump();
        expect(host.session.active, isFalse);
      }
      read.complete();
      final reply = await response;
      await tester.pump();
      expect(host.actions, isEmpty);
      expect(
        reply,
        containsPair('error', change == 'timeout' ? 'timeout' : 'stale'),
      );
      host.close();
    });
  }

  testWidgets('playLibrary plays the album queue at the pick', (tester) async {
    final host = await _Host.open(tester);
    host.library = (call) async {
      if (call.method == 'albumTracks') return _albumRows;
      throw MissingPluginException();
    };
    final reply = await _incoming(tester, {
      'type': 'command',
      'action': 'playLibrary',
      'kind': 'album',
      'albumId': 'al1',
      'trackId': 't2',
      'engineId': 1,
      'requestId': 20,
    });
    await tester.pump();
    expect(reply, containsPair('ok', true));
    final play = host.actions.single;
    expect(play.method, 'play');
    expect(play.arguments['trackId'], 't2');
    expect(play.arguments['trackIds'], ['t1', 't2', 't3']);
    expect(play.arguments['startIndex'], 1);

    // A pick the album no longer contains answers instead of playing.
    final stale = await _incoming(tester, {
      'type': 'command',
      'action': 'playLibrary',
      'kind': 'album',
      'albumId': 'al1',
      'trackId': 'zz',
      'engineId': 1,
      'requestId': 21,
    });
    expect(stale, containsPair('error', 'libraryChanged'));
    // Bad arguments and an unknown kind are refused, not thrown.
    expect(
      await _incoming(tester, {
        'type': 'command',
        'action': 'playLibrary',
        'kind': 'album',
        'albumId': 'al1',
        'engineId': 1,
        'requestId': 22,
      }),
      containsPair('error', 'failed'),
    );
    expect(
      await _incoming(tester, {
        'type': 'command',
        'action': 'playLibrary',
        'kind': 'radio',
        'trackId': 't1',
        'engineId': 1,
        'requestId': 23,
      }),
      containsPair('error', 'unsupported'),
    );
    expect(host.actions, hasLength(1));
    host.close();
  });

  testWidgets(
    'deck album pick plays through the session and lands on the new track',
    (tester) async {
      final host = await _Host.open(tester);
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
      );
      final reads = <String>[];
      host.library = (call) async {
        reads.add(call.method);
        switch (call.method) {
          case 'albums':
            return {'albums': _libAlbums, 'totalCount': 2};
          case 'albumTracks':
            return _albumRows;
          case 'artwork':
            return Uint8List.fromList(png);
        }
        throw MissingPluginException();
      };
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
      }

      final deck = host.deck;
      await _press(deck, 'Y');
      await settle();
      expect(deck.libraryOpen, isTrue);
      expect(deck.library.albumsTotal, 2);
      // A drills into the first album, down picks its second song, A plays it.
      await _press(deck, 'A');
      await settle();
      expect(deck.library.level, DeckLibraryLevel.album);
      expect(deck.library.albumSongs!.rows, hasLength(3));
      await _press(deck, 'down');
      expect(deck.library.albumCursor, 1);
      await _press(deck, 'A');
      await settle();
      final play = host.actions.single;
      expect(play.method, 'play');
      expect(play.arguments['trackId'], 't2');
      expect(play.arguments['trackIds'], ['t1', 't2', 't3']);
      expect(play.arguments['startIndex'], 1);
      // The ok closes the library before the new queue arrives.
      expect(deck.libraryOpen, isFalse);
      expect(deck.focus, DeckFocus.queue);
      // Native now reports the album queue: a new revision at the pick.
      host.revision = 8;
      host.items = [
        for (final row in _albumRows)
          {
            'id': row['id'],
            'title': row['title'],
            'artist': row['artist'],
            'durationMs': row['durationMs'],
          },
      ];
      host.sink.success({
        ..._state,
        'trackId': 't2',
        'title': 'Two',
        'queueRevision': 8,
        'queueIndex': 1,
        'playing': true,
      });
      await settle();
      expect(deck.queue!.revision, 8);
      expect(deck.queue!.current, 1);
      expect(deck.selected, 1);
      expect(deck.anchor.value!.revision, 8);
      expect(deck.anchor.value!.current, 1);
      // The deck read the catalog through the session, never directly: the
      // grid page plus the next-page prefetch while the total was unknown,
      // and the album list for the drill-in and again for the play.
      expect(reads.where((m) => m == 'albums'), hasLength(2));
      expect(reads.where((m) => m == 'albumTracks'), hasLength(2));
      host.close();
    },
  );

  testWidgets('without a catalog, library reads and plays are refused', (
    tester,
  ) async {
    final host = await _Host.open(tester, withLibrary: false);
    expect(
      await _incoming(tester, {
        'type': 'query',
        'what': 'libraryAlbums',
        'engineId': 1,
        'requestId': 40,
      }),
      containsPair('error', 'unsupported'),
    );
    expect(
      await _incoming(tester, {
        'type': 'command',
        'action': 'playLibrary',
        'kind': 'album',
        'albumId': 'al1',
        'trackId': 't1',
        'engineId': 1,
        'requestId': 41,
      }),
      containsPair('error', 'unavailable'),
    );
    host.close();
  });
  testWidgets('the deck shows the lyric pager only for static lyrics', (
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
    await _incoming(tester, {'type': 'locale', 'engineId': 1, 'tag': 'zh'});
    await _incoming(tester, _snapshot);
    await _incoming(tester, _anchor);
    await tester.pumpAndSettle();
    expect(find.text('上屏歌词'), findsNothing);

    // 上屏换成静态歌词：翻页键亮出，点一下发一条 lyricScroll。
    await _incoming(tester, {'type': 'lyrics', 'engineId': 1, 'static': true});
    await tester.pump();
    expect(find.text('上屏歌词'), findsOneWidget);
    await tester.tap(find.byTooltip('上屏歌词向后翻页'));
    await tester.pump();
    expect(messages.last, containsPair('action', 'lyricScroll'));
    expect(messages.last, containsPair('direction', 1));
    await tester.tap(find.byTooltip('上屏歌词向前翻页'));
    await tester.pump();
    expect(messages.last, containsPair('direction', -1));

    await _incoming(tester, {
      'engineId': 1,
      'type': 'lyrics',
      'static': false,
    });
    await tester.pump();
    expect(find.text('上屏歌词'), findsNothing);
    // 收起之后再点不到，也就不会再发命令。
    expect(find.byTooltip('上屏歌词向后翻页'), findsNothing);
  });

  testWidgets('lyricScroll pages the upper screen and is refused otherwise', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    final link = DuoUpperLink.instance..reset();
    addTearDown(link.reset);
    // 任何对象都能代表「上屏」来认领；这里用一枚棋子代替上屏根节点。
    final upper = Object();
    final pages = <int>[];
    var seen = link.pages;
    void onPage() {
      if (link.pages == seen) return;
      seen = link.pages;
      pages.add(link.direction);
    }

    link.addListener(onPage);
    addTearDown(() => link.removeListener(onPage));

    // 上屏进入静态歌词：下屏收到一条 lyrics 消息，翻页键亮出。
    link.claimStatic(upper);
    await tester.pump();
    expect(host.toDeck.last, containsPair('type', 'lyrics'));
    expect(host.toDeck.last, containsPair('static', true));
    expect(host.deck.lyricsStatic, isTrue);

    host.deck.pageLyrics(1);
    await tester.pump();
    expect(pages, [1]);
    host.deck.pageLyrics(-1);
    // 0 与其它方向不发。
    host.deck.pageLyrics(0);
    host.deck.pageLyrics(2);
    await tester.pump();
    expect(pages, [1, -1]);

    // 离开静态歌词：下屏收起翻页键，再发命令被拒。
    link.releaseStatic(upper);
    await tester.pump();
    expect(host.toDeck.last, containsPair('static', false));
    expect(host.deck.lyricsStatic, isFalse);
    host.deck.pageLyrics(1);
    await tester.pump();
    expect(pages, [1, -1]);
    expect(
      await _incoming(tester, {
        'type': 'command',
        'action': 'lyricScroll',
        'direction': 1,
        'engineId': 1,
        'requestId': 30,
      }),
      containsPair('error', 'unavailable'),
    );

    // 静态歌词期间换了引擎：新引擎从「不是静态」起算，补发一次当前状态。
    link.claimStatic(upper);
    await tester.pump();
    await host.reconnect(2);
    expect(
      host.toDeck.where((m) => m['type'] == 'lyrics').length,
      4,
      reason: 'true, false, true again, then the resend to the new engine',
    );
    expect(host.deck.lyricsStatic, isTrue);
    host.close();
  });

  testWidgets('cyclePlayMode follows the single-screen rotation into the snapshot', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    Future<Map> cycle(int request) async {
      final reply =
          await _incoming(tester, {
                'type': 'command',
                'action': 'cyclePlayMode',
                'engineId': 1,
                'requestId': request,
              })
              as Map;
      await settle();
      return reply;
    }

    Map snapshot() => host.toDeck.lastWhere((m) => m['type'] == 'playback');
    await settle();
    expect(host.player.playMode, PlayMode.loopAll);
    expect(snapshot()['playMode'], 'loopAll');
    expect(snapshot()['canCycleMode'], isTrue);
    // The full five-state rotation needs a player that offers smart radio.
    host.sink.success({..._state, 'smartRadioSupported': true});
    await settle();
    expect(host.player.supportsSmartRadio, isTrue);
    final seen = <String>[];
    for (var i = 0; i < 5; i++) {
      expect(await cycle(100 + i), containsPair('ok', true));
      seen.add(snapshot()['playMode'] as String);
    }
    expect(seen, [
      'smartRadio',
      'sequential',
      'shuffle',
      'loopOne',
      'loopAll',
    ]);
    expect(host.player.playMode, PlayMode.loopAll);
    host.close();
  });

  testWidgets('cyclePlayMode skips smart radio when the player has none', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    expect(host.player.supportsSmartRadio, isFalse);
    final reply =
        await _incoming(tester, {
              'type': 'command',
              'action': 'cyclePlayMode',
              'engineId': 1,
              'requestId': 110,
            })
            as Map;
    await tester.pump();
    await tester.pump();
    expect(reply, containsPair('ok', true));
    expect(host.player.playMode, PlayMode.sequential);
    expect(
      host.toDeck.lastWhere((m) => m['type'] == 'playback')['playMode'],
      'sequential',
    );
    host.close();
  });

  testWidgets('radio and podcasts refuse cyclePlayMode and report the lock', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    var request = 120;
    for (final id in ['radio:live', 'podcast:show:1']) {
      host.sink.success({..._state, 'trackId': id, 'title': ''});
      await settle();
      final reply =
          await _incoming(tester, {
                'type': 'command',
                'action': 'cyclePlayMode',
                'engineId': 1,
                'requestId': request++,
              })
              as Map;
      await settle();
      expect(reply, containsPair('error', 'unavailable'), reason: id);
      expect(host.player.playMode, PlayMode.loopAll, reason: id);
      final snap = host.toDeck.lastWhere((m) => m['type'] == 'playback');
      expect(snap['playMode'], 'loopAll', reason: id);
      expect(snap['canCycleMode'], isFalse, reason: id);
    }
    host.close();
  });

  testWidgets('a single-screen play mode change reaches the deck snapshot', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    await settle();
    host.player.playMode = PlayMode.shuffle;
    await settle();
    expect(
      host.toDeck.lastWhere((m) => m['type'] == 'playback')['playMode'],
      'shuffle',
    );
    host.player.playMode = PlayMode.loopOne;
    await settle();
    final snap = host.toDeck.lastWhere((m) => m['type'] == 'playback');
    expect(snap['playMode'], 'loopOne');
    expect(snap['canCycleMode'], isTrue);
    host.close();
  });

  testWidgets('cyclePlayMode ignores malformed input and reports a known mode', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    final reply =
        await _incoming(tester, {
              'type': 'command',
              'action': 'cyclePlayMode',
              'engineId': 1,
              'requestId': 130,
              'playMode': 'bogus',
              'canCycleMode': 7,
            })
            as Map;
    await tester.pump();
    await tester.pump();
    expect(reply, containsPair('ok', true));
    expect(host.player.playMode, PlayMode.sequential);
    for (final message in host.toDeck.where((m) => m['type'] == 'playback')) {
      expect(
        PlayMode.values.map((mode) => mode.name),
        contains(message['playMode']),
      );
      expect(message['canCycleMode'], isA<bool>());
    }
    host.close();
  });
  testWidgets('L2 cycles the main engine mode and the deck follows the snapshot', (
    tester,
  ) async {
    final host = await _Host.open(tester);
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    await settle();
    host.sink.success({..._state, 'smartRadioSupported': true});
    await settle();
    final deck = host.deck;
    expect(deck.playMode, PlayMode.loopAll);
    expect(deck.canCycleMode, isTrue);

    await _press(deck, 'L2');
    await settle();
    expect(host.player.playMode, PlayMode.smartRadio);
    expect(deck.playMode, PlayMode.smartRadio);
    expect(deck.anchor.value!.playMode, PlayMode.smartRadio);

    await _press(deck, 'L2');
    await settle();
    expect(host.player.playMode, PlayMode.sequential);
    expect(deck.playMode, PlayMode.sequential);

    // On radio L2 does nothing: the snapshot locks the mode and the icon.
    host.sink.success({..._state, 'trackId': 'radio:live', 'title': ''});
    await settle();
    expect(deck.canCycleMode, isFalse);
    await _press(deck, 'L2');
    await settle();
    expect(host.player.playMode, PlayMode.sequential);
    expect(deck.playMode, PlayMode.sequential);
    host.close();
  });
  testWidgets('a lyricScroll answers without a snapshot burst', (tester) async {
    final host = await _Host.open(tester);
    final link = DuoUpperLink.instance..reset();
    addTearDown(link.reset);
    final upper = Object();
    link.claimStatic(upper);
    await tester.pump();
    int snapshots() =>
        host.toDeck.where((m) => m['type'] == 'playback').length;
    final before = snapshots();
    host.deck.pageLyrics(1);
    await tester.pump();
    await tester.pump();
    expect(link.pages, 1);
    expect(snapshots(), before, reason: '翻页不是播放状态变化，不发快照');
    host.close();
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

  /// What the native queue snapshot answers with. A play replaces both the
  /// revision and the rows.
  List<Map<String, Object?>> items = _tracks;
  int failures = 0;
  bool holdToggle = false, failToggle = false;
  bool _closed = false;
  final toggleReplies = <Completer<void>>[];
  int id = 1;

  /// The `app.echo.platform/library` mock a library test installs. Unset
  /// methods behave like a host without the plugin.
  Future<Object?>? Function(MethodCall call)? library;

  static Future<_Host> open(
    WidgetTester tester, {
    bool withLibrary = true,
  }) async {
    final host = _Host(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockStreamHandler(_events, null);
      messenger.setMockMethodCallHandler(_methods, null);
      messenger.setMockMethodCallHandler(_library, null);
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
      messenger.setMockDecodedMessageHandler<Object?>(_lower, null);
    });
    if (withLibrary) {
      messenger.setMockMethodCallHandler(_library, (call) async {
        final handler = host.library;
        if (handler == null) throw MissingPluginException();
        return handler(call);
      });
    }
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
        return {'revision': host.revision, 'items': host.items};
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
      library: withLibrary ? LocalMusicLibrary.device : null,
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
