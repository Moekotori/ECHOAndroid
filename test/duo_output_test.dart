import 'dart:async';

import 'package:echo_mobile/features/duo/duo_console.dart';
import 'package:echo_mobile/features/duo/duo_output_panel.dart'
    show deckChipSplit;
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:echo_mobile/features/duo/duo_session.dart';
import 'package:echo_mobile/features/duo/deck_controller.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/signal_path.dart';
import 'package:echo_mobile/features/player/signal_path_sheet.dart';
import 'package:echo_mobile/features/settings/output_info.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _methods = MethodChannel('app.echo.platform/playback');
const _events = EventChannel('app.echo.platform/playback/state');

/// The deck's own channel, as the Kotlin host gives engine B a separate
/// bridge from the one engine A answers on.
const _lower = BasicMessageChannel<Object?>(
  'test/duo_output_lower',
  StandardMessageCodec(),
);

/// One native state event. `output` is a `LocalAudioOutput` name; paused, the
/// player reports neither a rate nor a depth.
Map<String, Object?> _state({
  bool playing = true,
  String output = 'usbExclusive',
  String? deviceName = 'KA17',
  int? sampleRateHz = 96000,
  int? bitDepth = 24,
}) => {
  'trackId': 'a',
  'title': 'Song',
  'artist': 'One',
  'queueRevision': 3,
  'queueIndex': 0,
  'playing': playing,
  'buffering': false,
  'positionMs': 1000,
  'durationMs': 180000,
  'speed': 1.0,
  'hasNext': true,
  'hasPrevious': false,
  'exclusive': output != 'system',
  'output': output,
  'deviceName': deviceName,
  'sampleRateHz': sampleRateHz,
  'bitDepth': bitDepth,
};

/// A reply's `data` the caller never mentioned, so an explicit null keeps
/// its meaning of "an empty answer".
const _unset = Object();

/// 双屏输出面板：主引擎一侧推送输出摘要、应答只读 `query`（文件前半），下屏一侧
/// 管焦点、芯片、面板与每秒轮询（后半，`_Deck`）。最后一条把两侧接到一起。
void main() {
  testWidgets(
    'output summary is pushed only on change, and again for a new deck',
    (tester) async {
      final rig = await _Rig.open(tester);
      expect(rig.outputs, hasLength(1));
      expect(rig.outputs.single['engineId'], 1);
      var output = rig.output;
      expect(
        (
          output.device,
          output.mode,
          output.format,
          output.usb,
          output.exclusive,
        ),
        ('KA17', '独占', '24 bit / 96 kHz', true, true),
      );

      // Paused: native stops reporting a format, and none is inferred.
      rig.push(
        _state(
          playing: false,
          output: 'usbReady',
          sampleRateHz: null,
          bitDepth: null,
        ),
      );
      await tester.pump();
      expect(rig.outputs, hasLength(2));
      output = rig.output;
      expect(
        (output.device, output.mode, output.format),
        ('KA17', '独占就绪', null),
      );

      // Resuming brings the numbers back.
      rig.push(_state());
      await tester.pump();
      expect(rig.output.format, '24 bit / 96 kHz');

      // Unplugging the DAC: waiting, then the system output.
      rig.push(
        _state(
          playing: false,
          output: 'usbDisconnected',
          deviceName: null,
          sampleRateHz: null,
          bitDepth: null,
        ),
      );
      await tester.pump();
      output = rig.output;
      expect(
        (output.device, output.mode, output.format),
        ('USB DAC', '等待连接', null),
      );

      rig.push(
        _state(
          playing: false,
          output: 'system',
          sampleRateHz: null,
          bitDepth: null,
        ),
      );
      await tester.pump();
      output = rig.output;
      expect((output.device, output.mode, output.usb), ('系统', '系统混音', false));
      expect(rig.outputs, hasLength(5));

      // Playing again on the system output changes the player but says nothing
      // new about where audio goes, so nothing is pushed.
      final anchors = rig.sent('playback');
      rig.push(_state(output: 'system', sampleRateHz: null, bitDepth: null));
      await tester.pump();
      expect(rig.player.playing, isTrue);
      expect(rig.sent('playback'), greaterThan(anchors));
      expect(rig.outputs, hasLength(5));

      // A deck that comes back is told the current output right away.
      rig.push(_state());
      await tester.pump();
      final before = rig.outputs.length;
      await rig.reconnect();
      expect(rig.outputs.length, before + 1);
      expect(rig.outputs.last['engineId'], 2);
      expect(rig.output.format, '24 bit / 96 kHz');
    },
  );

  testWidgets('a query answers with the single-screen signal path', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);
    final reply =
        await rig.send({'type': 'query', 'requestId': 1, 'what': 'signalPath'})
            as Map;
    expect(reply['requestId'], 1);
    expect(reply['ok'], isTrue);
    expect(reply['error'], isNull);

    // Same texts as the sheet on the upper screen, field by field.
    final deck = DeckSignalPath.fromMap(reply['data'] as Map);
    _expectSingleScreen(rig.single, deck);
    expect(deck.verdict, rig.single.verdict.label(rig.l10n));
    expect(deck.stages.map((stage) => stage.kind), [
      'source',
      'decode',
      'process',
      'output',
    ]);
    expect((deck.source.label, deck.output.label), ('来源', '输出'));
    expect((deck.output.value, deck.output.detail), ('24/96', 'KA17'));
    expect(deck.stages.last.facts, isNotEmpty);
    expect(deck.stages.last.integrity, 'intact');

    // Paused, the reported format is simply absent, never estimated.
    rig.push(
      _state(
        playing: false,
        output: 'usbReady',
        sampleRateHz: null,
        bitDepth: null,
      ),
    );
    await tester.pump();
    final paused = DeckSignalPath.fromMap(
      (await rig.send({'type': 'query', 'requestId': 2, 'what': 'signalPath'})
              as Map)['data']
          as Map,
    );
    _expectSingleScreen(rig.single, paused);
    expect(paused.output.value, '—');
  });

  testWidgets(
    'a query from a stale engine or with an old request id is refused',
    (tester) async {
      final rig = await _Rig.open(tester);
      final foreign =
          await rig.send({
                'type': 'query',
                'engineId': 2,
                'requestId': 1,
                'what': 'signalPath',
              })
              as Map;
      expect(foreign, {
        'requestId': 1,
        'ok': false,
        'error': 'stale',
        'data': null,
      });

      final ok = await rig.send({
        'type': 'query',
        'requestId': 4,
        'what': 'signalPath',
      });
      expect((ok as Map)['ok'], isTrue);

      // The counter is shared with playback commands.
      for (final message in [
        {'type': 'query', 'requestId': 4, 'what': 'signalPath'},
        {'type': 'command', 'requestId': 4, 'action': 'toggle'},
      ]) {
        final replay = await rig.send(message) as Map;
        expect(replay['error'], 'stale');
      }
      expect(rig.toggles, isEmpty);
      final next =
          await rig.send({
                'type': 'command',
                'requestId': 5,
                'action': 'toggle',
              })
              as Map;
      expect(next['ok'], isTrue);
      expect(rig.toggles, hasLength(1));

      // The deck restarting starts the counter over, for the new engine only.
      await rig.reconnect();
      final old =
          await rig.send({
                'type': 'query',
                'engineId': 1,
                'requestId': 1,
                'what': 'signalPath',
              })
              as Map;
      expect(old['error'], 'stale');
      final fresh =
          await rig.send({
                'type': 'query',
                'requestId': 1,
                'what': 'signalPath',
              })
              as Map;
      expect(fresh['ok'], isTrue);
    },
  );

  testWidgets('a held playback command does not delay a query', (tester) async {
    final rig = await _Rig.open(tester);
    rig.holdToggle = Completer<void>();
    Object? commandReply, queryReply;
    unawaited(
      rig
          .send({'type': 'command', 'requestId': 1, 'action': 'toggle'})
          .then((value) => commandReply = value),
    );
    await tester.pump();
    expect(rig.toggles, hasLength(1));
    expect(commandReply, isNull);

    unawaited(
      rig
          .send({'type': 'query', 'requestId': 2, 'what': 'signalPath'})
          .then((value) => queryReply = value),
    );
    await tester.pump();
    final query = queryReply as Map;
    expect(query['ok'], isTrue);
    expect(
      (query['data'] as Map)['verdict'],
      rig.single.verdict.label(rig.l10n),
    );
    expect(commandReply, isNull);

    rig.holdToggle!.complete();
    await tester.pump();
    expect((commandReply as Map)['ok'], isTrue);
  });

  testWidgets('no track is an empty answer, a failing read is an error', (
    tester,
  ) async {
    final rig = await _Rig.open(tester);

    rig.push({..._state(), 'trackId': null, 'title': null, 'artist': null});
    await tester.pump();
    final empty = await rig.send({
      'type': 'query',
      'requestId': 1,
      'what': 'signalPath',
    });
    expect(empty, {'requestId': 1, 'ok': true, 'error': null, 'data': null});
    // The device and its mode are still known without a track.
    expect((rig.output.device, rig.output.mode), ('KA17', '独占'));

    rig.failReads = true;
    final failed = await rig.send({
      'type': 'query',
      'requestId': 2,
      'what': 'signalPath',
    });
    expect(failed, {
      'requestId': 2,
      'ok': false,
      'error': 'failed',
      'data': null,
    });

    // The failure used up its id and leaves the next read unharmed.
    rig.failReads = false;
    final replay = await rig.send({
      'type': 'query',
      'requestId': 2,
      'what': 'signalPath',
    });
    expect((replay as Map)['error'], 'stale');
    rig.push(_state());
    await tester.pump();
    final recovered = await rig.send({
      'type': 'query',
      'requestId': 3,
      'what': 'signalPath',
    });
    expect((recovered as Map)['ok'], isTrue);
    expect(recovered['data'], isNotNull);

    // Unknown reads are refused by name rather than answered with junk.
    final unknown = await rig.send({
      'type': 'query',
      'requestId': 4,
      'what': 'nope',
    });
    expect(unknown, {
      'requestId': 4,
      'ok': false,
      'error': 'unsupported',
      'data': null,
    });
  });

  testWidgets(
    'usb diagnostics go over as native reported them; a failing read is said the same way',
    (tester) async {
      final rig = await _Rig.open(tester);
      rig.usbAnswer = _deckUsb;
      final reply =
          await rig.send({
                'type': 'query',
                'requestId': 1,
                'what': 'usbDiagnostics',
              })
              as Map;
      expect(reply['ok'], isTrue);
      expect(reply['error'], isNull);
      expect(reply['data'], _deckUsb, reason: 'The raw map, nothing reshaped');
      expect(rig.calls.map((call) => call.method), contains('usbDiagnostics'));

      // Nothing connected is an empty answer, not a failure.
      rig.usbAnswer = null;
      final empty =
          await rig.send({
                'type': 'query',
                'requestId': 2,
                'what': 'usbDiagnostics',
              })
              as Map;
      expect(empty['ok'], isTrue);
      expect(empty['data'], <String, Object?>{});

      // Native throwing is a failed read, and it uses its id up.
      rig.failUsb = true;
      final failed =
          await rig.send({
                'type': 'query',
                'requestId': 3,
                'what': 'usbDiagnostics',
              })
              as Map;
      expect(failed, {
        'requestId': 3,
        'ok': false,
        'error': 'failed',
        'data': null,
      });
      rig.failUsb = false;
      final replay =
          await rig.send({
                'type': 'query',
                'requestId': 3,
                'what': 'usbDiagnostics',
              })
              as Map;
      expect(replay['error'], 'stale');

      // A held command cannot delay the read either.
      rig.usbAnswer = _deckUsb;
      rig.holdToggle = Completer<void>();
      Object? commandReply, readReply;
      unawaited(
        rig
            .send({'type': 'command', 'requestId': 4, 'action': 'toggle'})
            .then((value) => commandReply = value),
      );
      await tester.pump();
      expect(commandReply, isNull);
      unawaited(
        rig
            .send({'type': 'query', 'requestId': 5, 'what': 'usbDiagnostics'})
            .then((value) => readReply = value),
      );
      await tester.pump();
      expect((readReply as Map)['ok'], isTrue);
      expect(((readReply as Map)['data'] as Map)['device'], 'HiBy FC4');
      expect(commandReply, isNull, reason: 'The command is still out');
      rig.holdToggle!.complete();
      await tester.pump();
      expect((commandReply as Map)['ok'], isTrue);
    },
  );

  testWidgets(
    'setExclusive reaches the playback channel only as a fresh bool from the current deck',
    (tester) async {
      final rig = await _Rig.open(tester);
      final ok =
          await rig.send({
                'type': 'command',
                'requestId': 1,
                'action': 'setExclusive',
                'enabled': false,
              })
              as Map;
      expect(ok, {'requestId': 1, 'ok': true, 'error': null});
      expect(rig.exclusives.single.arguments, {'enabled': false});

      // Anything that is not a bool is refused before it reaches native.
      var request = 1;
      for (final bad in ['no', 1, null]) {
        final reply =
            await rig.send({
                  'type': 'command',
                  'requestId': ++request,
                  'action': 'setExclusive',
                  'enabled': bad,
                })
                as Map;
        expect(reply['error'], 'unavailable', reason: 'enabled: $bad');
        expect(reply['ok'], isFalse);
      }
      expect(rig.exclusives, hasLength(1));

      // An old request id, then an old engine.
      final replay =
          await rig.send({
                'type': 'command',
                'requestId': request,
                'action': 'setExclusive',
                'enabled': true,
              })
              as Map;
      expect(replay['error'], 'stale');
      await rig.reconnect();
      final oldDeck =
          await rig.send({
                'type': 'command',
                'engineId': 1,
                'requestId': 1,
                'action': 'setExclusive',
                'enabled': true,
              })
              as Map;
      expect(oldDeck['error'], 'stale');
      expect(rig.exclusives, hasLength(1));

      // A refusal from native comes back as a failure, not as a success.
      rig.failExclusive = true;
      final failed =
          await rig.send({
                'type': 'command',
                'requestId': 1,
                'action': 'setExclusive',
                'enabled': true,
              })
              as Map;
      expect(failed, {'requestId': 1, 'ok': false, 'error': 'failed'});
      expect(rig.exclusives, hasLength(2));
      expect(rig.output.exclusive, isTrue, reason: 'Nothing changed');
    },
  );

  // ───────────────────────── The lower screen ─────────────────────────

  // Widths below are what Noto Sans SC measures at 13 px on a 640 dp bar.
  test('the chip cuts the device name first and scales the format last', () {
    // (room, name, tail) -> (name, tail), to a hair.
    void split(
      double room,
      double name,
      double tail,
      double outName,
      double outTail,
    ) {
      final result = deckChipSplit(room: room, name: name, tail: tail);
      expect(result.name, closeTo(outName, 0.01));
      expect(result.tail, closeTo(outTail, 0.01));
    }

    // Widths are what Noto Sans SC measures at 13 px on a 640 dp bar.
    // Fits: both keep their size (the tail gets what is left, uses less).
    split(285.9, 62.1, 137.8, 62.1, 217.8);
    split(285.9, 180.1, 72.6, 180.1, 99.8);
    // A long name is cut while the mode and the format stay full size.
    split(285.9, 180.1, 137.8, 142.1, 137.8);
    // A long DSD format shrinks a little; the name keeps its size.
    split(285.9, 62.1, 250.1, 62.1, 217.8);
    // Both long: the name is cut, to 96 at the most, before the tail gives
    // way, and the tail never drops below 70% of its own size.
    split(285.9, 146.2, 250.1, 96, 183.9);
    // English on the same bar: about 180 dp of room. The name still keeps
    // its size; the tail is at 71%.
    split(180.1, 62.1, 137.8, 62.1, 112);
    // A chip too narrow for both still leaves the tail 70% of the room.
    split(20, 62.1, 250.1, 0, 14);
    // Narrower than the icon: nothing to share, and nothing negative.
    split(-3.5, 62.1, 250.1, 0, 0);
    // No tail: the name takes the room.
    split(100, 180.1, 0, 100, 0);
  });

  testWidgets(
    'the top bar ends at the chip: A opens the panel, B closes it onto the chip, ↓ enters the page',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load(current: 1);
      expect(ui.rowSelected(1), isTrue);
      expect(ui.chipSelected, isFalse);

      await ui.press('up'); // row 0
      expect(ui.rowSelected(0), isTrue);
      await ui.press('up'); // the play-queue button
      expect(ui.topTabSelected(0), isTrue, reason: '↑ lands on the queue button');
      expect(find.textContaining('进入队列'), findsOneWidget);
      // → opens the album page under the albums button; → moves onto the
      // chip with that page still beneath; → at the right end stays put.
      await ui.press('right');
      await ui.settle();
      expect(ui.topTabSelected(1), isTrue);
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      await ui.press('right');
      expect(ui.chipSelected, isTrue);
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      expect(find.textContaining('输出信息'), findsOneWidget);
      await ui.press('right');
      expect(ui.chipSelected, isTrue, reason: 'Right end stops at the chip');
      await ui.settle();
      ui.messages.clear();

      // A opens the panel over the page; B closes it back onto the chip.
      await ui.press('A');
      await ui.settle();
      expect(ui.panel, findsOneWidget);
      expect(find.textContaining('展开收起'), findsOneWidget);
      await ui.press('B');
      expect(ui.panel, findsNothing);
      expect(ui.chipSelected, isTrue, reason: 'Closing returns to the chip');
      expect(find.textContaining('输出信息'), findsOneWidget);

      // ← back over the albums button, ← again shows the queue page while
      // the keys stay on its button; ↓ enters the queue list.
      await ui.press('left');
      expect(ui.topTabSelected(1), isTrue);
      await ui.press('left');
      expect(find.byKey(const ValueKey('duo-library')), findsNothing);
      expect(ui.topTabSelected(0), isTrue);
      expect(ui.rowSelected(0), isFalse, reason: 'The keys stay on the bar');
      await ui.press('down');
      expect(ui.rowSelected(0), isTrue);
      expect(find.textContaining('快进退'), findsOneWidget);

      // Y still toggles the album page: open on the grid, close to the queue.
      await ui.press('Y');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      await ui.press('Y');
      expect(find.byKey(const ValueKey('duo-library')), findsNothing);
      expect(ui.rowSelected(0), isTrue, reason: 'Y closing lands on the queue');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'from the chip, R1, L1 and X skip and toggle without moving the top bar',
    (tester) async {
      final bare = _Bare(tester, 'test/duo_output_skip');
      await bare.open();
      await bare.toChip();
      expect(bare.deck.selected, 0);
      final reveal = bare.deck.reveal;

      await bare.key('R1');
      expect(bare.commands.single['action'], 'next');
      expect(bare.deck.focus, DeckFocus.top);
      expect(bare.deck.top, DeckTop.output);
      expect(bare.deck.selected, 0, reason: 'Until the engine says more');
      expect(bare.deck.reveal, reveal, reason: 'Nothing new to scroll to');
      await bare.index(1);
      expect(bare.deck.focus, DeckFocus.top);
      expect(bare.deck.top, DeckTop.output);
      expect(bare.deck.selected, 1);
      expect(bare.deck.reveal, reveal + 1);

      await bare.key('L1');
      expect(bare.commands.last['action'], 'previous');
      expect(bare.deck.top, DeckTop.output);
      await bare.index(0);
      expect(bare.deck.selected, 0);
      expect(bare.deck.focus, DeckFocus.top);

      await bare.key('X');
      expect(bare.commands.last['action'], 'toggle');
      expect(bare.deck.focus, DeckFocus.top);
      expect(bare.deck.top, DeckTop.output);
    },
  );

  testWidgets('R1 on the chip at the last track changes nothing', (
    tester,
  ) async {
    final bare = _Bare(tester, 'test/duo_output_last');
    await bare.open(current: 2, hasNext: false);
    await bare.toChip();
    expect(bare.deck.selected, 0);
    await bare.key('R1');
    expect(bare.commands, isEmpty, reason: 'There is no next track to ask for');
    expect(bare.deck.focus, DeckFocus.top);
    expect(bare.deck.top, DeckTop.output);
    expect(bare.deck.selected, 0);
  });

  testWidgets(
    'in the panel ←→ change pages, ↑↓ and A work the rows, and only the page that reads is polled',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      expect(ui.panel, findsOneWidget);
      expect(
        find.byKey(const ValueKey('duo-queue-list')),
        findsOneWidget,
        reason: 'The panel covers the queue, it does not replace it',
      );
      expect(find.text('Bit-Perfect'), findsOneWidget);
      // Shown once at the top and again on the stages that carry it.
      expect(find.text('16 bit / 44.1 kHz'), findsWidgets);
      expect(find.text('KA17'), findsWidgets);
      expect(ui.stageSelected(0), isTrue);
      expect(ui.tabSelected(DeckPage.signalPath), isTrue);

      await ui.press('right');
      await ui.settle();
      expect(ui.tabSelected(DeckPage.usbDiagnostics), isTrue);
      expect(find.text('HiBy FC4'), findsOneWidget);
      expect(
        ui.usbSelected(0),
        isTrue,
        reason: 'A page opens on its first row',
      );
      expect(ui.queries.last['what'], 'usbDiagnostics');
      expect(
        ui.queries.last.containsKey('poll'),
        isFalse,
        reason: 'The first read answers the key',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(ui.queries.last['poll'], isTrue);
      expect(ui.queries, hasLength(3));
      await ui.press('right');
      expect(
        ui.tabSelected(DeckPage.usbDiagnostics),
        isTrue,
        reason: 'There is no third page',
      );
      await ui.press('left');
      await ui.settle();
      expect(ui.tabSelected(DeckPage.signalPath), isTrue);
      expect(find.text('Bit-Perfect'), findsOneWidget);
      expect(
        ui.stageSelected(0),
        isTrue,
        reason: 'A page opens on its first row',
      );
      final usb = ui.queries.where(
        (query) => query['what'] == 'usbDiagnostics',
      );
      expect(usb, hasLength(2));
      await tester.pump(const Duration(seconds: 1));
      expect(
        ui.queries.where((query) => query['what'] == 'usbDiagnostics'),
        hasLength(2),
        reason: 'Leaving the page stopped its poll',
      );

      await ui.press('down', repeat: 2);
      await ui.settle();
      expect(ui.stageSelected(3), isTrue);
      ui.expectStageVisible(3);
      await ui.press('up');
      expect(ui.stageSelected(2), isTrue);
      await ui.press('up', repeat: 5);
      expect(ui.stageSelected(0), isTrue, reason: 'Clamped at the first row');

      await ui.press('A');
      await ui.settle();
      expect(find.text('44.1 kHz'), findsOneWidget);
      expect(find.text('位深'), findsOneWidget);
      await ui.press('A');
      await ui.settle();
      expect(find.text('44.1 kHz'), findsNothing);
      // A stage without details has nothing to expand.
      await ui.press('down');
      await ui.press('A');
      expect(find.byIcon(Icons.expand_less_rounded), findsNothing);
      expect(tester.takeException(), isNull);

      // The poll is marked, and reads and commands draw from one counter.
      await tester.pump(const Duration(seconds: 1));
      expect(ui.queries.last['poll'], isTrue);
      expect(ui.queries.last['requestId'], 6);
      await ui.press('X');
      expect(ui.commands.last['action'], 'toggle');
      await tester.pump(const Duration(seconds: 1));
      expect(ui.ids, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'B folds a row back first, and closes the panel once nothing is folded',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();

      // The signal path folds its stage first.
      await ui.press('A');
      await ui.settle();
      expect(find.text('44.1 kHz'), findsOneWidget);
      await ui.press('B');
      expect(ui.panel, findsOneWidget);
      expect(find.text('44.1 kHz'), findsNothing);
      await ui.press('B');
      expect(ui.panel, findsNothing);
      expect(
        ui.chipSelected,
        isTrue,
        reason: 'Closing lands on the output button',
      );

      // The diagnostics page folds its row first, too.
      await ui.press('A');
      await ui.settle();
      expect(ui.panel, findsOneWidget, reason: 'A on the chip opens the panel');
      await ui.press('right');
      await ui.settle();
      await ui.press('A');
      await ui.settle();
      expect(find.text('类别／接口数／流接口数'), findsOneWidget);
      await ui.press('B');
      expect(ui.panel, findsOneWidget);
      expect(find.text('类别／接口数／流接口数'), findsNothing);
      await ui.press('B');
      expect(ui.panel, findsNothing);
      expect(
        ui.chipSelected,
        isTrue,
        reason: 'It closes onto where it was opened',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the diagnostics page shows its fixed rows: ↑↓ stay inside, A and a tap fold a row',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('right');
      await ui.settle();
      expect(find.text('HiBy FC4'), findsOneWidget);
      expect(find.text('2AB6:0100'), findsOneWidget);

      await ui.press('down', repeat: 8);
      await ui.settle();
      expect(ui.usbSelected(6), isTrue);
      await ui.press('down');
      expect(ui.usbSelected(6), isTrue, reason: 'Clamped at the last row');
      ui.expectUsbVisible(6);
      await ui.press('up', repeat: 8);
      expect(ui.usbSelected(0), isTrue, reason: 'Clamped at the first row');

      // The device row: interfaces and the descriptor's errors.
      await ui.press('A');
      await ui.settle();
      expect(find.text('类别／接口数／流接口数'), findsOneWidget);
      expect(find.text('2 / 3 / 1'), findsOneWidget);
      await ui.press('A');
      await ui.settle();
      expect(find.text('类别／接口数／流接口数'), findsNothing);

      // The rates native supports, and the one the deck asked for.
      await ui.press('down', repeat: 1);
      await ui.press('A');
      await ui.settle();
      expect(find.text('96 kHz'), findsOneWidget);
      expect(find.text('44100, 48000, 96000, 192000'), findsOneWidget);
      expect(find.text('16, 24'), findsOneWidget);
      await ui.press('down');
      await ui.press('A');
      await ui.settle();
      expect(find.text('async-feedback'), findsOneWidget);
      expect(
        find.text('explicit feedback endpoint / readback verified'),
        findsOneWidget,
      );
      await ui.press('down', repeat: 1);
      await ui.press('A');
      await ui.settle();
      expect(find.text('96 kHz / 8 B/frame'), findsOneWidget);
      expect(find.text('3 / 1'), findsOneWidget);
      expect(find.text('0 s'), findsOneWidget);
      await ui.press('down');
      await ui.press('A');
      await ui.settle();
      expect(find.text('0 / 0'), findsWidgets);
      ui.expectUsbVisible(6);

      // Fold back and take the selection home, so the rows are on screen.
      await ui.press('A');
      await ui.press('up', repeat: 6);
      await ui.settle();

      // A tap selects a row and folds it, like a stage.
      await tester.tap(ui.usbRow(2));
      await ui.settle();
      expect(ui.usbSelected(2), isTrue);
      expect(find.text('44100, 48000, 96000, 192000'), findsNothing);
      await tester.tap(ui.usbRow(2));
      await ui.settle();
      expect(find.text('44100, 48000, 96000, 192000'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the diagnostics poll moves the values in place, keeps the fold, and a failed read is said inline',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('right');
      await ui.settle();
      expect(find.text('3560 / 3400 / 3840'), findsOneWidget);

      // The next poll reports a later sample of the same session.
      var sample = 0;
      ui.answer = (query) {
        sample++;
        return ui.reply(
          query,
          data: _deckUsbSample(
            queued: 3560 + sample * 40,
            minQueued: 3400 + sample * 40,
            ageMs: sample * 1000,
          ),
        );
      };
      await tester.pump(const Duration(seconds: 1));
      await ui.settle();
      expect(find.text('3600 / 3440 / 3840'), findsOneWidget);

      // The fold and the selection survive the refresh.
      await ui.press('A');
      await ui.settle();
      expect(find.text('类别／接口数／流接口数'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await ui.settle();
      expect(find.text('3640 / 3480 / 3840'), findsOneWidget);
      expect(find.text('类别／接口数／流接口数'), findsOneWidget);
      expect(ui.usbSelected(0), isTrue);

      // A failed read is said inline, and the last good answer stays.
      ui.answer = (query) => ui.reply(query, ok: false, error: 'failed');
      await tester.pump(const Duration(seconds: 1));
      await ui.settle();
      expect(find.text('读取失败，正在重试'), findsOneWidget);
      expect(find.text('HiBy FC4'), findsOneWidget);
      expect(find.text('3640 / 3480 / 3840'), findsOneWidget);

      // It recovers by itself.
      ui.answer = null;
      await tester.pump(const Duration(seconds: 1));
      await ui.settle();
      expect(find.text('读取失败，正在重试'), findsNothing);
      expect(find.text('3560 / 3400 / 3840'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'without a DAC the page asks for one, and a later answer fills the rows in',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      ui.answer = (query) => ui.reply(
        query,
        data: query['what'] == 'usbDiagnostics' ? <String, Object?>{} : null,
      );
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('right');
      await ui.settle();
      expect(find.text('请先连接 USB DAC'), findsOneWidget);
      expect(ui.messages.last['what'], 'usbDiagnostics');
      await ui.press('down', repeat: 2);
      await ui.press('up');
      expect(
        find.byKey(const ValueKey('duo-panel-usb-device')),
        findsNothing,
        reason: 'There are no rows to move in',
      );

      // Plugged in: the next poll fills the page in, on the first row.
      ui.answer = (query) => ui.reply(query, data: _deckUsb);
      await tester.pump(const Duration(seconds: 1));
      await ui.settle();
      expect(find.text('HiBy FC4'), findsOneWidget);
      expect(ui.usbSelected(0), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'X, L1 and R1 reach the transport from the diagnostics page too',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load(playing: false);
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('right');
      await ui.settle();
      await ui.press('X');
      await ui.press('L1');
      await ui.press('R1');
      expect(ui.commands.map((command) => command['action']), [
        'toggle',
        'previous',
        'next',
      ]);
      expect(ui.panel, findsOneWidget);
      expect(ui.usbSelected(0), isTrue);
      // Reads and commands draw from one counter.
      expect(ui.ids, [1, 2, 3, 4, 5]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('an answer to a page that is no longer shown is dropped', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.output();
    await ui.load();
    await tester.tap(ui.chip);
    await ui.settle();
    await ui.press('right');
    await ui.settle();
    expect(find.text('HiBy FC4'), findsOneWidget);
    ui.holdUsb = Completer<Object?>();
    await tester.pump(const Duration(seconds: 1));
    expect(ui.queries, hasLength(3));
    final held = ui.queries.last;
    expect(held['what'], 'usbDiagnostics');

    // The page moves on; the stuck answer belongs to it no longer. Only the
    // diagnostics read is held, so the signal path reads as usual.
    await ui.press('left');
    await ui.settle();
    expect(find.text('Bit-Perfect'), findsOneWidget);
    ui.holdUsb!.complete(ui.reply(held));
    await ui.settle();
    expect(find.text('Bit-Perfect'), findsOneWidget);
    expect(find.text('HiBy FC4'), findsNothing);
    expect(
      find.text('读取失败，正在重试'),
      findsNothing,
      reason: 'A dropped answer changes nothing, let alone fails a read',
    );
    expect(find.byKey(const ValueKey('duo-panel-usb-device')), findsNothing);
    expect(ui.tabSelected(DeckPage.signalPath), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'X, L1 and R1 work with the panel open; ←→ seek again once it is closed',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      // Paused, so the position the seeks start from does not move.
      await ui.load(playing: false);
      await tester.tap(ui.chip);
      await ui.settle();
      expect(ui.panel, findsOneWidget);
      await ui.press('X');
      await ui.press('L1');
      await ui.press('R1');
      expect(ui.commands.map((m) => m['action']), [
        'toggle',
        'previous',
        'next',
      ]);
      expect(
        ui.panel,
        findsOneWidget,
        reason: 'L and R change the track, not where the selection is',
      );
      expect(ui.stageSelected(0), isTrue);
      // While the panel is open, ← → belong to the pages.
      await ui.press('right');
      await ui.press('left');
      await ui.settle();
      expect(ui.commands, hasLength(3));
      expect(ui.tabSelected(DeckPage.signalPath), isTrue);

      // Touch: a row selects and expands, a tab switches, ✕ closes.
      await tester.tap(ui.stage(2));
      await ui.settle();
      expect(ui.stageSelected(2), isTrue);
      expect(find.text('均衡器'), findsOneWidget);
      await tester.tap(ui.tab(DeckPage.usbDiagnostics));
      await tester.pump();
      expect(ui.tabSelected(DeckPage.usbDiagnostics), isTrue);
      await tester.tap(find.byKey(const ValueKey('duo-panel-close')));
      await tester.pump();
      expect(ui.panel, findsNothing);
      expect(
        ui.chipSelected,
        isTrue,
        reason: 'Closing lands on the output button',
      );
      await ui.press('down'); // into the queue list, where ←→ seek
      expect(find.textContaining('快进退'), findsOneWidget);

      await ui.press('right');
      expect(ui.commands.last['action'], 'seek');
      expect(ui.commands.last['positionMs'], 35000);
      await ui.press('left');
      expect(ui.commands.last['positionMs'], 30000);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the last row of the signal path is the USB exclusive switch: ↓ reaches it, and A, the row or the switch flips it once',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      expect(find.text('USB 独占'), findsOneWidget);
      expect(ui.switchSelected, isFalse);
      expect(ui.switchValue, isTrue, reason: 'What the engine reported');

      await ui.press('down', repeat: 5);
      expect(ui.stageSelected(4), isFalse);
      expect(ui.switchSelected, isTrue);
      ui.expectVisible(ui.switchRow);
      expect(find.textContaining('A 开关 USB 独占'), findsOneWidget);
      expect(find.textContaining('展开收起'), findsNothing);
      await ui.press('down');
      expect(ui.switchSelected, isTrue, reason: 'There is no row below');
      await ui.press('up');
      expect(ui.stageSelected(4), isTrue);
      expect(find.textContaining('展开收起'), findsOneWidget);
      await ui.press('down');
      expect(ui.switchSelected, isTrue);

      // One change at a time, numbered together with the reads.
      await ui.press('A');
      expect(ui.commands.single['action'], 'setExclusive');
      expect(ui.commands.single['enabled'], isFalse);
      expect(ui.commands.single['requestId'], ui.queries.length + 1);
      expect(
        ui.switchValue,
        isFalse,
        reason: 'It shows the state it asked for',
      );
      final switchWidget = find.descendant(
        of: ui.switchRow,
        matching: find.byType(Switch),
      );
      await ui.press('A');
      await tester.tap(ui.switchRow);
      await tester.tap(switchWidget);
      await ui.settle();
      expect(ui.commands, hasLength(1), reason: 'The first is still out');
      expect(find.text('均衡器'), findsNothing, reason: 'A here expands nothing');
      expect(ui.switchSelected, isTrue);

      // The engine reports the state that was asked for.
      await ui.output(exclusive: false);
      expect(ui.switchValue, isFalse);
      expect(ui.commands, hasLength(1));

      // That releases it. The row, then the switch itself. A tap lays out
      // no frame of its own, so the switch is read after one.
      await tester.tap(ui.switchRow);
      await tester.pump();
      expect(ui.commands, hasLength(2));
      expect(ui.commands.last['enabled'], isTrue);
      expect(ui.switchValue, isTrue);
      await ui.output(exclusive: true);
      await tester.tap(switchWidget);
      await tester.pump();
      expect(ui.commands, hasLength(3));
      expect(ui.commands.last['enabled'], isFalse);
      expect(ui.commands.last['requestId'], ui.ids.last);
      await ui.output(exclusive: false);
      expect(ui.switchValue, isFalse);

      // B still closes, onto the output button; ↓ then enters the queue.
      await ui.press('B');
      expect(ui.panel, findsNothing);
      expect(ui.chipSelected, isTrue);
      await ui.press('down');
      expect(ui.chipSelected, isFalse);
      expect(find.textContaining('快进退'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a change that is refused, or that nothing confirms, releases the switch and says so',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('down', repeat: 5);
      expect(ui.switchSelected, isTrue);

      // The engine answers that it did not happen.
      ui.commandReply = (command) => {
        'ok': false,
        'error': 'failed',
        'requestId': command['requestId'],
      };
      await ui.press('A');
      await ui.settle();
      expect(ui.commands.single['action'], 'setExclusive');
      expect(find.text('操作未完成，请重试'), findsOneWidget);
      expect(ui.switchValue, isTrue, reason: 'Back to what the engine said');

      // Released, so A asks again. This time nothing answers at all.
      ui.holdCommand = Completer<Object?>();
      await ui.press('A');
      expect(ui.commands, hasLength(2));
      expect(ui.switchValue, isFalse, reason: 'Out, so it shows the target');
      await tester.pump(const Duration(seconds: 4));
      expect(ui.switchValue, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(ui.switchValue, isTrue, reason: 'Five seconds is enough');
      expect(find.text('连接超时，请检查播放状态'), findsOneWidget);

      // Released by the timeout as well.
      ui.holdCommand = null;
      ui.commandReply = null;
      await ui.press('A');
      expect(ui.commands, hasLength(3));
      expect(ui.switchValue, isFalse);
      await ui.output(exclusive: false);
      expect(ui.switchValue, isFalse);
      await ui.press('A');
      expect(ui.commands, hasLength(4));
      expect(ui.commands.last['enabled'], isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'when a stage comes or goes, a selection on the switch stays on the switch',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output();
      await ui.load();
      await tester.tap(ui.chip);
      await ui.settle();
      await ui.press('down', repeat: 5);
      expect(ui.switchSelected, isTrue);
      expect(find.text('升频'), findsOneWidget);

      // Nothing is resampled: the stage above the switch is gone.
      ui.answer = (query) =>
          ui.reply(query, data: _deckPathWithout('resample'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('升频'), findsNothing);
      expect(ui.switchSelected, isTrue);
      expect(ui.stageSelected(3), isFalse, reason: 'Not the row it moved to');
      ui.expectVisible(ui.switchRow);

      // And it is back: the selection does not stay where the switch was.
      ui.answer = null;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('升频'), findsOneWidget);
      expect(ui.switchSelected, isTrue);
      expect(ui.stageSelected(4), isFalse);
      expect(find.textContaining('A 开关 USB 独占'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the chip shows what was sent: a long name is cut, the format never, and a missing format stays missing',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.load();
      expect(find.text('输出设备'), findsOneWidget);
      final before = tester.getRect(ui.chip);
      await ui.output(device: 'FiiO KA17');
      expect(tester.getRect(ui.chip), before, reason: 'The bar does not move');
      expect(find.text('FiiO KA17'), findsOneWidget);
      expect(find.text('独占'), findsOneWidget);
      expect(find.text('24 bit / 96 kHz'), findsOneWidget);

      // Paused: native reports no format, so none is shown and none is kept.
      await ui.output(device: 'FiiO KA17', mode: '独占就绪', format: null);
      expect(find.text('独占就绪'), findsOneWidget);
      expect(find.text('24 bit / 96 kHz'), findsNothing);
      expect(find.text('独占'), findsNothing);
      await ui.output(device: 'FiiO KA17');
      expect(find.text('24 bit / 96 kHz'), findsOneWidget);

      // System output and an unplugged DAC read as on the single screen.
      await ui.output(device: '系统', mode: '系统混音', format: '48 kHz', usb: false);
      expect(find.text('系统输出'), findsOneWidget);
      expect(find.text('系统混音'), findsNothing);
      await ui.output(device: 'USB DAC', mode: '等待连接', format: null);
      expect(find.text('USB DAC'), findsOneWidget);
      expect(find.text('等待连接'), findsOneWidget);

      // A long name is cut to the room the mode leaves. The mode keeps its
      // own size and is never cut itself.
      await ui.output(device: 'X' * 80, mode: '独占', format: null);
      final name = tester.renderObject<RenderParagraph>(
        find.byKey(const ValueKey('duo-output-device')),
      );
      final mode = tester.renderObject<RenderParagraph>(find.text('独占'));
      expect(name.didExceedMaxLines, isTrue);
      expect(name.size.width, lessThan(tester.getSize(ui.chip).width));
      expect(mode.didExceedMaxLines, isFalse);
      expect(mode.size.width, lessThan(60));
      expect(find.text('X' * 80), findsOneWidget);

      // In a wide language on a narrow chip the format shrinks; it is still
      // all there and nothing overflows.
      await ui.output();
      await ui.send({'type': 'locale', 'tag': 'en'});
      expect(find.text('Output device'), findsNothing);
      expect(find.text('24 bit / 96 kHz'), findsOneWidget);
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('24 bit / 96 kHz'))
            .didExceedMaxLines,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an empty queue opens the library on A and on Y; the panel still says so',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.output(device: 'KA17', mode: '独占就绪', format: null);
      // An empty catalog on both library tabs; everything else answers as
      // usual.
      ui.answer = (query) => ui.reply(
        query,
        data: (query['what'] as String).startsWith('library')
            ? const {'total': 0, 'offset': 0, 'items': []}
            : null,
      );
      await ui.load(current: null, count: 0);
      expect(find.text('队列为空'), findsOneWidget);

      // A on an empty queue is the way into the library, like the empty
      // state's button; an empty catalog is said, and Y closes again.
      await ui.press('A');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      expect(find.text('曲库为空'), findsOneWidget);
      await ui.press('Y');
      expect(find.byKey(const ValueKey('duo-library')), findsNothing);

      await ui.press('up');
      expect(ui.topTabSelected(0), isTrue, reason: 'An empty queue reaches its button');
      await ui.press('Y');
      await ui.settle();
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      await ui.press('Y');
      expect(find.byKey(const ValueKey('duo-library')), findsNothing);
      expect(ui.chipSelected, isFalse, reason: 'Closing lands on the queue');

      // Across the top bar to the chip: A still opens the panel, which says
      // not playing.
      await ui.press('up');
      expect(ui.topTabSelected(0), isTrue);
      await ui.press('right'); // albums page opens
      await ui.settle();
      await ui.press('right'); // chip
      expect(ui.chipSelected, isTrue);
      await ui.press('A');
      await ui.settle();
      expect(ui.panel, findsOneWidget);
      expect(find.text('未在播放'), findsOneWidget);
      expect(
        find.text('KA17 · 独占就绪'),
        findsOneWidget,
        reason: 'The output is still worth reading',
      );

      // Y over the open panel: the panel makes way, the library opens.
      await ui.press('Y');
      await ui.settle();
      expect(ui.panel, findsNothing);
      expect(find.byKey(const ValueKey('duo-library')), findsOneWidget);
      expect(
        ui.commands,
        isEmpty,
        reason: 'Opening the library reads, it never commands',
      );
      await ui.press('Y');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a failed or stuck read is said inline and retried; a read in flight is not repeated',
    (tester) async {
      final ui = await _Deck.open(tester);
      await ui.load();
      ui.answer = (query) => ui.reply(query, ok: false, error: 'failed');
      await tester.tap(ui.chip);
      await ui.settle();
      expect(find.text('读取失败，正在重试'), findsOneWidget);
      expect(
        find.textContaining('展开收起'),
        findsOneWidget,
        reason: 'No notice replaces the hints',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(ui.queries, hasLength(2), reason: 'The next poll asks again');
      await tester.pump(const Duration(seconds: 3));
      expect(ui.queries, hasLength(5));
      expect(tester.takeException(), isNull);

      // It recovers by itself.
      ui.answer = null;
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('读取失败，正在重试'), findsNothing);
      expect(find.text('Bit-Perfect'), findsOneWidget);

      // The last good answer stays on screen while a later one fails.
      ui.answer = (query) => ui.reply(query, ok: false, error: 'failed');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Bit-Perfect'), findsOneWidget);
      expect(find.text('读取失败，正在重试'), findsOneWidget);

      // A read still waiting for its answer is not sent again.
      ui.hold = Completer<Object?>();
      ui.answer = null;
      await tester.pump(const Duration(seconds: 1));
      expect(ui.queries, hasLength(8));
      await tester.pump(const Duration(seconds: 2));
      expect(ui.queries, hasLength(8));
      ui.hold!.complete(ui.reply(ui.queries.last));
      await ui.settle();
      expect(find.text('读取失败，正在重试'), findsNothing);
      ui.hold = null;

      // Three seconds without an answer is a failed read, then a retry.
      ui.hold = Completer<Object?>();
      await tester.pump(const Duration(seconds: 1));
      ui.hold = null;
      expect(ui.queries, hasLength(9));
      await tester.pump(const Duration(seconds: 2));
      expect(ui.queries, hasLength(9));
      expect(find.text('读取失败，正在重试'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('读取失败，正在重试'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('读取失败，正在重试'), findsNothing);
      expect(find.text('Bit-Perfect'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a new engine starts clean: queue focus, no panel, no old output, a restarted counter',
    (tester) async {
      const channel = BasicMessageChannel<Object?>(
        'test/duo_output_engine',
        StandardMessageCodec(),
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      var engine = 1;
      final sent = <Map>[];
      messenger.setMockDecodedMessageHandler<Object?>(channel, (raw) async {
        final message = raw as Map;
        if (message['type'] == 'ready') return engine;
        sent.add(message);
        return {
          'requestId': message['requestId'],
          'ok': true,
          'error': null,
          'data': _deckPath,
        };
      });
      addTearDown(
        () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
      );
      final deck = DeckController(channel: channel);
      await deck.connect();
      Future<void> key(String key) async {
        for (final phase in ['down', 'up']) {
          await deck.receive({
            'type': 'key',
            'key': key,
            'phase': phase,
            'engineId': engine,
          });
        }
      }

      await deck.receive({
        'type': 'output',
        'engineId': 1,
        'device': 'KA17',
        'mode': '独占',
        'format': '24 bit / 96 kHz',
        'usb': true,
        'exclusive': true,
      });
      await deck.receive({'engineId': 1, ..._deckQueue(0)});
      await deck.receive({'engineId': 1, ..._deckAnchor(0)});
      await key('up'); // the play-queue button
      await key('right'); // albums page opens under the albums button
      await key('right'); // onto the chip
      await key('A'); // the panel opens over it
      await tester.pump();
      expect(deck.focus, DeckFocus.panel);
      expect(deck.output?.device, 'KA17');
      expect(deck.path, isNotNull);

      // A USB exclusive change is out, its reply in and its state not come.
      for (var i = 0; i < deck.path!.stages.length; i++) {
        await key('down');
      }
      await key('A');
      expect(deck.exclusivePending, isFalse);
      await tester.pump();

      engine = 2;
      await deck.connect();
      expect(deck.focus, DeckFocus.queue);
      expect(deck.panelOpen, isFalse);
      expect(deck.path, isNull);
      expect(deck.output, isNull);
      // The new engine is not asked about the old one's change.
      expect(deck.exclusivePending, isNull);
      expect(sent.where((m) => m['action'] == 'setExclusive'), hasLength(1));
      await tester.pump(const Duration(seconds: 3));
      expect(
        sent.where(
          (m) => m['type'] == 'query' && m['what'] == 'signalPath',
        ),
        hasLength(1),
        reason: 'Only the new engine is asked for its path, once',
      );

      deck.openPanel();
      await tester.pump();
      expect(sent.last['requestId'], 1);
      // Disposed means no polling at all.
      final reads = sent.length;
      deck.dispose();
      await tester.pump(const Duration(seconds: 3));
      expect(sent, hasLength(reads));
    },
  );

  testWidgets(
    'the deck and engine A agree on the wire: one counter, marked polls, no format while paused',
    (tester) async {
      final deck = DeckController(channel: _lower);
      final rig = await _Rig.open(tester, deck: deck);
      expect(deck.synced, isTrue);
      expect(
        (deck.output?.device, deck.output?.mode, deck.output?.format),
        ('KA17', '独占', '24 bit / 96 kHz'),
      );

      deck.openPanel();
      await tester.pump();
      expect(deck.read, DeckRead.ready);
      expect(deck.path?.verdict, rig.single.verdict.label(rig.l10n));
      expect(deck.path?.stages.map((stage) => stage.kind), [
        'source',
        'decode',
        'process',
        'output',
      ]);

      // Once a second while open, and marked as the poll.
      await tester.pump(const Duration(seconds: 1));
      expect(rig.fromDeck.last['poll'], isTrue);
      // The single screen's own shorthand for the output format.
      expect(
        (deck.path?.output.value, deck.path?.output.detail),
        ('24/96', 'KA17'),
      );

      // Paused: native reports no format, and neither side fills one in.
      rig.push(
        _state(
          playing: false,
          output: 'usbReady',
          sampleRateHz: null,
          bitDepth: null,
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(deck.read, DeckRead.ready);
      expect(deck.output?.format, isNull);
      expect(deck.path?.output.value, '—');

      // A playback command after the reads is answered, not refused as stale.
      await deck.receive({
        'type': 'key',
        'key': 'X',
        'phase': 'down',
        'engineId': rig.id,
      });
      await tester.pump();
      expect(rig.toggles, hasLength(1));
      expect(
        [
          for (final message in rig.fromDeck.skip(1))
            (message['type'], message['requestId'], message['poll']),
        ],
        [
          ('query', 1, null),
          ('query', 2, true),
          ('query', 3, true),
          ('command', 4, null),
        ],
      );
      deck.closePanel();
    },
  );

  testWidgets(
    'the deck and engine A agree on a USB exclusive change, on the same counter',
    (tester) async {
      final deck = DeckController(channel: _lower);
      final rig = await _Rig.open(tester, deck: deck);
      deck.openPanel();
      await tester.pump();
      expect(deck.output?.exclusive, isTrue);
      deck.panelRow = deck.path!.stages.length;
      expect(deck.onSwitch, isTrue);

      deck.toggleExclusive();
      expect(deck.exclusivePending, isFalse);
      await tester.pump();
      expect(rig.exclusives.single.arguments, {'enabled': false});
      // Reads and the change draw from one counter.
      expect(
        [
          for (final message in rig.fromDeck.skip(1))
            (message['type'], message['requestId'], message['action']),
        ],
        [('query', 1, null), ('command', 2, 'setExclusive')],
      );

      // The reply alone is not a confirmation: a second flip is refused.
      deck.toggleExclusive();
      await tester.pump();
      expect(rig.exclusives, hasLength(1));
      expect(deck.exclusivePending, isFalse);

      // Native applies it, and the output summary follows.
      rig.push({..._state(), 'exclusive': false});
      await tester.pump();
      expect(rig.output.exclusive, isFalse);
      expect(deck.output?.exclusive, isFalse);
      expect(deck.exclusivePending, isNull);

      // And back on the same way.
      deck.toggleExclusive();
      await tester.pump();
      expect(deck.exclusivePending, isTrue);
      expect(rig.exclusives.last.arguments, {'enabled': true});
      rig.push(_state());
      await tester.pump();
      expect(deck.exclusivePending, isNull);
      expect(deck.output?.exclusive, isTrue);

      // A refusal from native comes back through the session as a failure.
      rig.failExclusive = true;
      deck.toggleExclusive();
      expect(deck.exclusivePending, isFalse);
      await tester.pump();
      expect(rig.exclusives, hasLength(3));
      expect(rig.exclusives.last.arguments, {'enabled': false});
      expect(deck.exclusivePending, isNull);
      expect(deck.notice, DeckNotice.actionFailed);
      expect(deck.output?.exclusive, isTrue);
      deck.closePanel();
    },
  );
  test('a playback snapshot with an unknown or missing play mode falls back', () {
    final missing = DeckAnchor.fromMap(
      {..._deckAnchor(0)}
        ..remove('playMode')
        ..remove('canCycleMode'),
    );
    expect(missing.playMode, PlayMode.loopAll);
    expect(missing.canCycleMode, isTrue);

    final bogus = DeckAnchor.fromMap({
      ..._deckAnchor(0),
      'playMode': 'bogus',
      'canCycleMode': 7,
    });
    expect(bogus.playMode, PlayMode.loopAll);
    expect(bogus.canCycleMode, isTrue);

    final nonString = DeckAnchor.fromMap({
      ..._deckAnchor(0),
      'playMode': 7,
    });
    expect(nonString.playMode, PlayMode.loopAll);

    for (final mode in PlayMode.values) {
      final ok = DeckAnchor.fromMap({
        ..._deckAnchor(0),
        'playMode': mode.name,
        'canCycleMode': false,
      });
      expect(ok.playMode, mode);
      expect(ok.canCycleMode, isFalse);
    }
  });

  testWidgets('L2 sends cyclePlayMode and the mode button follows snapshots', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load(playing: false);
    final button = find.byKey(const ValueKey('duo-transport-mode'));
    expect(button, findsOneWidget);
    IconData icon() => tester
        .widget<Icon>(
          find.descendant(of: button, matching: find.byType(Icon)),
        )
        .icon!;
    String? tip() => tester.widget<IconButton>(button).tooltip;
    expect(icon(), Icons.repeat_rounded);
    expect(tip(), '播放方式：列表循环');

    await ui.press('L2');
    await ui.settle();
    expect(ui.commands.single['action'], 'cyclePlayMode');

    // The deck never guesses the next mode; the snapshot decides the icon.
    final icons = {
      PlayMode.smartRadio: (Icons.sensors_rounded, '本地智能电台'),
      PlayMode.sequential: (Icons.arrow_right_alt_rounded, '顺序播放'),
      PlayMode.shuffle: (Icons.shuffle_rounded, '随机播放'),
      PlayMode.loopOne: (Icons.repeat_one_rounded, '单曲循环'),
      PlayMode.loopAll: (Icons.repeat_rounded, '列表循环'),
    };
    var seq = 1;
    for (final entry in icons.entries) {
      await ui.send(
        _deckAnchor(0, seq: ++seq, playing: false, playMode: entry.key.name),
      );
      await ui.settle();
      expect(icon(), entry.value.$1, reason: entry.key.name);
      expect(tip(), '播放方式：${entry.value.$2}', reason: entry.key.name);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('radio, podcasts and an empty queue grey out the mode button', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    final button = find.byKey(const ValueKey('duo-transport-mode'));
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);

    await ui.send(_deckAnchor(0, seq: 2, canCycleMode: false));
    await ui.settle();
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await ui.press('L2');
    await ui.settle();
    expect(ui.commands, isEmpty, reason: 'radio and podcasts have no mode');
    expect(
      find.descendant(of: button, matching: find.byType(Icon)),
      findsOneWidget,
    );
    // No track: nothing to cycle either.
    await ui.send(_deckAnchor(null, seq: 3));
    await ui.settle();
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await ui.press('L2');
    await ui.settle();
    expect(ui.commands, isEmpty);
  });

  testWidgets('tapping the mode button sends cyclePlayMode; a refusal notices', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    final button = find.byKey(const ValueKey('duo-transport-mode'));
    await tester.tap(button);
    await ui.settle();
    expect(ui.commands.single['action'], 'cyclePlayMode');
    expect(ui.commands.single['type'], 'command');

    ui.commandReply = (message) => {
      'requestId': message['requestId'],
      'ok': false,
      'error': 'unavailable',
    };
    await tester.tap(button);
    await ui.settle();
    expect(ui.commands, hasLength(2));
    expect(find.text('操作未完成，请重试'), findsOneWidget);
  });
  testWidgets('L2 ignores long-press repeats, duplicate downs and orphan ups', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    await ui.press('L2', repeat: 5);
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(1),
      reason: 'a held L2 keeps one step',
    );

    // 重连之外再试同一键的两种坏序列：重复 down 只走一步，孤儿 up 不出事。
    await ui.send({'type': 'key', 'key': 'L2', 'phase': 'down'});
    await ui.send({'type': 'key', 'key': 'L2', 'phase': 'down'});
    await ui.send({'type': 'key', 'key': 'L2', 'phase': 'up'});
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(2),
    );
    await ui.send({'type': 'key', 'key': 'L2', 'phase': 'up'});
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(2),
      reason: 'an orphan up changes nothing',
    );
  });

  testWidgets('L2 cycles the mode with the output panel open', (tester) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    await tester.tap(ui.chip);
    await ui.settle();
    expect(ui.panel, findsOneWidget);
    await ui.press('L2');
    await ui.settle();
    expect(ui.commands.last['action'], 'cyclePlayMode');
    expect(ui.panel, findsOneWidget, reason: 'the mode cycle is not navigation');
  });

  testWidgets('a track switch out of radio arms the mode button again', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    final button = find.byKey(const ValueKey('duo-transport-mode'));
    await ui.send(_deckAnchor(0, seq: 2, canCycleMode: false));
    await ui.settle();
    expect(tester.widget<IconButton>(button).onPressed, isNull);

    // 换回普通曲目：队列与快照到齐后按钮回来，L2 照常发命令。
    await ui.send(_deckQueue(0));
    await ui.send(_deckAnchor(0, seq: 3));
    await ui.settle();
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    await ui.press('L2');
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(1),
    );
  });

  testWidgets('a cyclePlayMode that never answers times out and stays usable', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    final button = find.byKey(const ValueKey('duo-transport-mode'));
    ui.holdCommand = Completer<Object?>();
    await tester.tap(button);
    await tester.pump();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(1),
    );

    // 没有回答：五秒后报超时，按钮不卡死。
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('连接超时，请检查播放状态'), findsOneWidget);
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);

    // 迟到的失败回复落地无副作用，按钮接着用。
    ui.holdCommand?.complete({
      'requestId': ui.commands.last['requestId'],
      'ok': false,
      'error': 'unavailable',
    });
    ui.holdCommand = null;
    await ui.settle();
    expect(find.text('操作未完成，请重试'), findsNothing);
    await tester.tap(button);
    await ui.settle();
    expect(
      ui.commands.where((m) => m['action'] == 'cyclePlayMode'),
      hasLength(2),
    );
    expect(find.text('操作未完成，请重试'), findsNothing);
  });

  testWidgets('a late exclusive refusal leaves the next switch pending', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.output();
    await ui.load();
    await tester.tap(ui.chip);
    await ui.settle();
    await ui.press('down', repeat: 5);
    final first = Completer<Object?>();
    ui.holdCommand = first;
    await ui.press('A');
    final id = ui.commands.single['requestId'];
    await ui.output(exclusive: false);
    ui.holdCommand = null;
    await ui.press('A');
    expect(ui.switchValue, isTrue);
    first.complete({'ok': false, 'requestId': id, 'error': 'failed'});
    await ui.settle();
    expect(ui.switchValue, isTrue);
    expect(find.text('操作未完成，请重试'), findsNothing);
    await ui.output(exclusive: true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('static lyrics can be paged on a narrow lower display', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    await ui.send({'type': 'locale', 'tag': 'en'});
    tester.view.physicalSize = const Size(800, 720);
    await ui.send({'type': 'lyrics', 'static': true});
    await ui.settle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Page the upper lyrics down'));
    await ui.settle();
    expect(ui.commands.last['action'], 'lyricScroll');
    expect(ui.commands.last['direction'], 1);
  });

  testWidgets('a lyricScroll refused after the pager closed stays quiet', (
    tester,
  ) async {
    final ui = await _Deck.open(tester);
    await ui.load();
    await ui.send({'type': 'lyrics', 'static': true});
    await ui.settle();
    expect(find.text('上屏歌词'), findsOneWidget);
    // 扣住回复，让拒绝落在翻页键收起之后。
    ui.holdCommand = Completer<Object?>();
    await tester.tap(find.byTooltip('上屏歌词向后翻页'));
    await tester.pump();
    expect(
      ui.commands.where((m) => m['action'] == 'lyricScroll'),
      hasLength(1),
    );
    // 命令还在路上时上屏离开了静态歌词：翻页键已收起，
    // 迟到的拒绝只是旧请求的回声，不该再弹「操作未完成」。
    await ui.send({'type': 'lyrics', 'static': false});
    await ui.settle();
    expect(find.text('上屏歌词'), findsNothing);
    ui.holdCommand?.complete({
      'requestId': ui.commands.last['requestId'],
      'ok': false,
      'error': 'unavailable',
    });
    await ui.settle();
    expect(find.text('操作未完成，请重试'), findsNothing);
  });

}

/// [_deckPath] without one stage, as when nothing is resampled.
Map<String, Object?> _deckPathWithout(String kind) => {
  ..._deckPath,
  'stages': [
    for (final stage in _deckPath['stages'] as List)
      if (stage['kind'] != kind) stage,
  ],
};

/// One answer to `signalPath`, in the shape engine A sends it: five stages,
/// only some of which have details.
const _deckPath = {
  'verdict': 'Bit-Perfect',
  'integrity': 'intact',
  'source': {'label': '来源', 'value': '16 bit / 44.1 kHz', 'detail': 'FLAC'},
  'output': {'label': '输出', 'value': '24 bit / 96 kHz', 'detail': 'KA17'},
  'stages': [
    {
      'kind': 'source',
      'title': '来源',
      'value': '本地文件',
      'format': 'FLAC',
      'mark': 'pass',
      'integrity': 'intact',
      'facts': [
        {'label': '采样率', 'value': '44.1 kHz', 'muted': false},
        {'label': '位深', 'value': '16 bit', 'muted': false},
      ],
    },
    {
      'kind': 'decode',
      'title': '解码',
      'value': 'FLAC 解码器',
      'format': '16 bit / 44.1 kHz',
      'mark': 'pass',
      'integrity': 'intact',
      'facts': <Map<String, Object?>>[],
    },
    {
      'kind': 'process',
      'title': '音效处理',
      'value': '未开启',
      'format': '—',
      'mark': 'bypassed',
      'integrity': 'intact',
      'facts': [
        {'label': '均衡器', 'value': '未开启', 'muted': true},
      ],
    },
    {
      'kind': 'resample',
      'title': '升频',
      'value': '96 kHz',
      'format': '24 bit / 96 kHz',
      'mark': 'changes',
      'integrity': 'altered',
      'facts': [
        {'label': '升采样率', 'value': '96 kHz', 'muted': false},
      ],
    },
    {
      'kind': 'output',
      'title': '输出',
      'value': 'KA17',
      'format': '24 bit / 96 kHz',
      'mark': 'pass',
      'integrity': 'intact',
      'facts': [
        {'label': '设备', 'value': 'KA17', 'muted': false},
      ],
    },
  ],
};

/// One native diagnostics answer, the way `MobileAudioSettings` fills it in
/// for a connected DAC inside an exclusive session.
const _deckUsb = <String, Object?>{
  'device': 'HiBy FC4',
  'vendorId': 10934,
  'productId': 256,
  'transport': 'usbExclusive',
  'audioClass': '2',
  'interfaceCount': 3,
  'streamingInterfaceCount': 1,
  'isochronous': true,
  'feedback': true,
  'endpointSummary': 'async out, feedback in',
  'descriptorError': null,
  'requestError': null,
  'supportedRates': [44100, 48000, 96000, 192000],
  'supportedDepths': [16, 24],
  'supportedChannels': [2],
  'requestedRate': 96000,
  'bitPerfect': 'active',
  'volume': <String, Object?>{
    'requested': 'hardware',
    'effective': 'hardware',
    'hardwareDb': -32.0,
    'readbackVerified': true,
    'checked': true,
    'handoff': false,
    'reason': null,
    'closed': false,
  },
  'rules': [
    {
      'id': 'async-feedback',
      'reason': 'explicit feedback endpoint',
      'verification': 'readback verified',
    },
  ],
  'transfer': <String, Object?>{
    'queuedFrames': 3560,
    'minQueuedFrames': 3400,
    'capacityFrames': 3840,
    'sampleRateHz': 96000,
    'bytesPerFrame': 8,
    'audioUrbs': 3,
    'feedbackUrbs': 1,
    'audioPacketErrors': 0,
    'feedbackPacketErrors': 0,
    'submitFailures': 0,
    'reapFailures': 0,
    'supplyGapCount': 0,
    'supplyGapFrames': 0,
    'invalidFeedbackCount': 0,
    'lastErrorSource': null,
    'lastErrorCode': null,
    'fatal': false,
    'closed': false,
    'ageMs': 120,
  },
};

/// A later answer: the transfer queue moved on while the page stayed open.
Map<String, Object?> _deckUsbSample({
  int queued = 3560,
  int minQueued = 3400,
  int ageMs = 120,
}) {
  final next = Map<String, Object?>.from(_deckUsb);
  final transfer = Map<String, Object?>.from(_deckUsb['transfer'] as Map);
  transfer['queuedFrames'] = queued;
  transfer['minQueuedFrames'] = minQueued;
  transfer['ageMs'] = ageMs;
  next['transfer'] = transfer;
  return next;
}

Map<String, Object?> _deckQueue(int? current, {int count = 3}) => {
  'type': 'queueSnapshot',
  'revision': 7,
  'currentIndex': current,
  'items': [
    for (var index = 0; index < count; index++)
      {
        'id': 'track-$index',
        'title': 'Track $index',
        'artist': 'Artist',
        'durationMs': 180000,
      },
  ],
};

/// Thirty seconds into a three-minute track, so either way of seeking is
/// visible.
Map<String, Object?> _deckAnchor(
  int? current, {
  bool playing = true,
  int seq = 1,
  bool? hasNext,
  bool? hasPrevious,
  String playMode = 'loopAll',
  bool canCycleMode = true,
}) => {
  'type': 'playback',
  'seq': seq,
  'revision': 7,
  'currentIndex': current,
  'positionMs': 30000,
  'durationMs': 180000,
  'playing': playing,
  'buffering': false,
  'playIntent': playing,
  'speed': 1.0,
  'hasTrack': current != null,
  'canSeek': current != null,
  'hasNext': hasNext ?? current != null,
  'hasPrevious': hasPrevious ?? current != null,
  'playMode': playMode,
  'canCycleMode': canCycleMode,
};

/// The lower screen as the device runs it: the production console on the
/// production channel, with the Kotlin host replaced by a recorder that
/// answers reads with [_deckPath].
class _Deck {
  _Deck(this.tester);

  final WidgetTester tester;

  /// Everything the deck sent the host, `ready` excepted.
  final messages = <Map>[];

  /// How the host answers a read. Null answers with [_deckPath].
  Map<String, Object?> Function(Map query)? answer;

  /// How the host answers a command. Null answers `ok`.
  Map<String, Object?> Function(Map command)? commandReply;

  /// While set, a read waits on this instead of being answered.
  Completer<Object?>? hold;

  /// Same, for the diagnostics reads only.
  Completer<Object?>? holdUsb;

  /// While set, a command waits on this instead of being answered.
  Completer<Object?>? holdCommand;

  static Future<_Deck> open(WidgetTester tester) async {
    final ui = _Deck(tester);
    await ui._mount();
    return ui;
  }

  Future<void> _mount() async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final message = raw as Map;
      if (message['type'] == 'ready') return 1;
      messages.add(message);
      if (message['type'] == 'query') {
        final held = hold;
        // Returned by itself: a future inside a chain of `??` is not awaited.
        if (held != null) return held.future;
        final heldUsb = holdUsb;
        if (heldUsb != null && message['what'] == 'usbDiagnostics') {
          return heldUsb.future;
        }
        return answer?.call(message) ?? reply(message);
      }
      final held = holdCommand;
      if (held != null) return held.future;
      return commandReply?.call(message) ??
          {'ok': true, 'requestId': message['requestId']};
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null),
    );
    await tester.pumpWidget(const DuoConsole());
    await tester.pump();
    await send({'type': 'locale', 'tag': 'zh'});
  }

  Map<String, Object?> reply(
    Map query, {
    Object? data = _unset,
    bool ok = true,
    String? error,
  }) => {
    'requestId': query['requestId'],
    'ok': ok,
    'error': error,
    // Diagnostics default to their own answer; the path to its.
    'data': identical(data, _unset)
        ? (query['what'] == 'usbDiagnostics' ? _deckUsb : _deckPath)
        : data,
  };

  /// Host → deck, then a frame.
  Future<void> send(Map<String, Object?> data) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      duoBridge.name,
      duoBridge.codec.encodeMessage({'engineId': 1, ...data}),
      (_) {},
    );
    await tester.pump();
  }

  /// A gamepad key, down, any repeats, and up.
  Future<void> press(String key, {int repeat = 0}) async {
    for (final phase in ['down', ...List.filled(repeat, 'repeat'), 'up']) {
      await send({'type': 'key', 'key': key, 'phase': phase});
    }
  }

  /// Two frames: enough for an answer that came back during the first.
  Future<void> settle() async {
    await tester.pump();
    await tester.pump();
  }

  /// A queue and a matching playback anchor: three tracks unless said so.
  Future<void> load({
    int? current = 0,
    int count = 3,
    bool playing = true,
  }) async {
    await send(_deckQueue(current, count: count));
    await send(_deckAnchor(current, playing: playing));
    await settle();
  }

  Future<void> output({
    String device = 'KA17',
    String mode = '独占',
    String? format = '24 bit / 96 kHz',
    bool usb = true,
    bool? exclusive,
  }) => send({
    'type': 'output',
    'device': device,
    'mode': mode,
    'format': format,
    'usb': usb,
    'exclusive': exclusive ?? usb,
  });

  Finder get chip => find.byKey(const ValueKey('duo-output-chip'));
  Finder topTab(int index) => find.byKey(
    ValueKey('duo-lib-tab-${['queue', 'albums'][index]}'),
  );
  Finder get panel => find.byKey(const ValueKey('duo-output-panel'));
  Finder get switchRow => find.byKey(const ValueKey('duo-panel-exclusive'));
  Finder row(int index) => find.byKey(ValueKey('duo-queue-row-$index'));
  Finder stage(int index) => find.byKey(ValueKey('duo-panel-stage-$index'));
  Finder usbRow(int index) =>
      find.byKey(ValueKey('duo-panel-usb-${DeckUsbRow.values[index].name}'));
  Finder tab(DeckPage page) =>
      find.byKey(ValueKey('duo-panel-tab-${page.name}'));

  bool _selected(Finder finder) =>
      tester.widget<Semantics>(finder).properties.selected == true;

  bool get chipSelected => _selected(chip);
  bool topTabSelected(int index) =>
      _selected(find.descendant(of: topTab(index), matching: find.byType(Semantics)).first);
  bool get switchSelected => _selected(switchRow);
  bool rowSelected(int index) => _selected(row(index));
  bool stageSelected(int index) => _selected(stage(index));
  bool usbSelected(int index) => _selected(usbRow(index));
  bool tabSelected(DeckPage page) => _selected(
    find.descendant(of: tab(page), matching: find.byType(Semantics)).first,
  );

  /// What the USB exclusive switch shows: the last state reported, or the
  /// one a change is waiting for.
  bool get switchValue => tester
      .widget<Switch>(
        find.descendant(of: switchRow, matching: find.byType(Switch)),
      )
      .value;

  Iterable<Map> get queries => messages.where((m) => m['type'] == 'query');
  Iterable<Map> get commands => messages.where((m) => m['type'] != 'query');

  /// Every request the deck made, in order, whatever kind it was.
  List<int?> get ids => [
    for (final message in messages) message['requestId'] as int?,
  ];

  /// The row lies whole inside the scrolling part of the panel.
  void expectVisible(Finder finder) {
    final rect = tester.getRect(finder);
    final viewport = tester.getRect(
      find.descendant(of: panel, matching: find.byType(SingleChildScrollView)),
    );
    expect(rect.top, greaterThanOrEqualTo(viewport.top));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
  }

  void expectStageVisible(int index) => expectVisible(stage(index));
  void expectUsbVisible(int index) => expectVisible(usbRow(index));
}

/// A `DeckController` on its own, with a host that records what it is sent
/// and answers `ok`. For what reads better off the controller than off the
/// screen.
class _Bare {
  _Bare(this.tester, String channel)
    : deck = DeckController(
        channel: BasicMessageChannel<Object?>(channel, StandardMessageCodec()),
      ) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(deck.channel, (raw) async {
      final message = raw as Map;
      if (message['type'] == 'ready') return 1;
      sent.add(message);
      return {'ok': true, 'requestId': message['requestId']};
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(deck.channel, null),
    );
    addTearDown(deck.dispose);
  }

  final WidgetTester tester;
  final DeckController deck;

  /// Everything the deck sent the host, `ready` excepted.
  final sent = <Map>[];

  /// The commands only: the library reads that crossing the albums button
  /// brings along are not commands.
  Iterable<Map> get commands => sent.where((m) => m['type'] != 'query');

  int _seq = 1;

  /// Connected, with a queue of three and a matching anchor.
  Future<void> open({int current = 0, bool hasNext = true}) async {
    await deck.connect();
    await deck.receive({'engineId': 1, ..._deckQueue(current)});
    await deck.receive({
      'engineId': 1,
      ..._deckAnchor(current, hasNext: hasNext),
    });
  }

  /// A gamepad key, down and up.
  Future<void> key(String key) async {
    for (final phase in ['down', 'up']) {
      await deck.receive({
        'type': 'key',
        'engineId': 1,
        'key': key,
        'phase': phase,
      });
    }
  }

  /// The engine says another track is current, as after a skip. The queue
  /// index comes first, then the anchor that agrees with it: until both have,
  /// the deck is not settled and ↑ does nothing.
  Future<void> index(int current) async {
    await deck.receive({
      'type': 'queueIndex',
      'engineId': 1,
      'revision': 7,
      'currentIndex': current,
    });
    await deck.receive({'engineId': 1, ..._deckAnchor(current, seq: ++_seq)});
  }

  /// Onto the chip: up from the first row. Bounded, so a queue that is not
  /// settled fails here instead of looping.
  Future<void> toChip() async {
    for (var i = 0; i < 8 && deck.focus != DeckFocus.top; i++) {
      await key('up');
    }
    expect(deck.focus, DeckFocus.top, reason: '↑ reaches the top bar');
    while (!(deck.top == DeckTop.output)) {
      await key('right');
    }
    expect(deck.top, DeckTop.output, reason: '→ reaches the chip');
  }
}

/// Every text the deck received is the one the single-screen sheet would show.
void _expectSingleScreen(SignalPath path, DeckSignalPath deck) {
  expect(deck.integrity, path.integrity.name);
  expect(
    (deck.source.label, deck.source.value, deck.source.detail),
    (path.source.label, path.source.value, path.source.detail),
  );
  expect(
    (deck.output.label, deck.output.value, deck.output.detail),
    (path.output.label, path.output.value, path.output.detail),
  );
  expect(deck.stages, hasLength(path.stages.length));
  for (var i = 0; i < path.stages.length; i++) {
    final stage = path.stages[i], shown = deck.stages[i];
    expect(
      (
        shown.kind,
        shown.title,
        shown.value,
        shown.format,
        shown.mark,
        shown.integrity,
      ),
      (
        stage.kind.name,
        stage.title,
        stage.value,
        stage.format,
        stage.mark.name,
        stage.integrity.name,
      ),
    );
    expect(
      shown.facts.map((fact) => (fact.label, fact.value, fact.muted)),
      stage.facts.map((fact) => (fact.label, fact.value, fact.muted)),
    );
  }
}

Future<Object?> _incoming(WidgetTester tester, Map data) async {
  final result = Completer<Object?>();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    duoBridge.name,
    duoBridge.codec.encodeMessage(data),
    (reply) => result.complete(duoBridge.codec.decodeMessage(reply)),
  );
  return result.future;
}

/// Engine A wired the way `AppShell` wires it, over a real player that is fed
/// native state events. The deck is a recorder on the other end, unless a
/// real `DeckController` is passed, in which case the host is played in
/// between the two engines.
class _Rig {
  _Rig(this.tester);

  final WidgetTester tester;
  final local = ValueNotifier(true);
  final toDeck = <Map>[];
  final fromDeck = <Map>[];
  final calls = <MethodCall>[];
  late final DuoSession session;
  late final PlayerController player;
  late final SettingsController settings;
  late MockStreamHandlerEventSink sink;
  // Rebuilt whenever the app rebuilds, so not final.
  late BuildContext shell;
  Completer<void>? holdToggle;
  bool failReads = false;
  bool failExclusive = false;
  Object? usbAnswer;
  bool failUsb = false;
  int id = 1;

  static Future<_Rig> open(WidgetTester tester, {DeckController? deck}) async {
    final rig = _Rig(tester);
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() {
      deck?.dispose();
      rig.session.dispose();
      rig.settings.dispose();
      rig.player.dispose();
      rig.local.dispose();
      messenger.setMockStreamHandler(_events, null);
      messenger.setMockMethodCallHandler(_methods, null);
      messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null);
      messenger.setMockDecodedMessageHandler<Object?>(_lower, null);
    });
    messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (_, listener) {
          rig.sink = listener;
          listener.success(_state());
        },
      ),
    );
    messenger.setMockMethodCallHandler(_methods, (call) async {
      rig.calls.add(call);
      if (call.method == 'queueSnapshot') {
        return {
          'revision': 3,
          'items': [
            {'id': 'a', 'title': 'Song', 'artist': 'One', 'durationMs': 180000},
          ],
        };
      }
      if (call.method == 'toggle') await rig.holdToggle?.future;
      if (call.method == 'setExclusive' && rig.failExclusive) {
        throw PlatformException(code: 'usb_busy');
      }
      if (call.method == 'usbDiagnostics') {
        if (rig.failUsb) throw PlatformException(code: 'usb_read');
        return rig.usbAnswer;
      }
      return null;
    });
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final data = raw as Map;
      if (data['type'] == 'status') return {'available': true};
      rig.toDeck.add(data);
      await deck?.receive(data);
      return true;
    });
    if (deck != null) {
      // The host between the two engines. It answers the deck's `ready` with
      // the engine id; engine A is told afterwards, in `open`, because on the
      // device the deck holds its id before the first sync reaches it.
      messenger.setMockDecodedMessageHandler<Object?>(deck.channel, (
        raw,
      ) async {
        final message = raw as Map;
        rig.fromDeck.add(message);
        if (message['type'] == 'ready') return rig.id;
        return _incoming(tester, {'engineId': rig.id, ...message});
      });
    }
    rig.player = PlayerController(playback: LocalPlayback.device!);
    rig.settings = SettingsController();
    await tester.pumpWidget(
      SettingsScope(
        settings: rig.settings,
        child: PlayerScope(
          player: rig.player,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: appLocalizationDelegates,
            home: Builder(
              builder: (context) {
                rig.shell = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    rig.session = DuoSession(
      player: rig.player,
      playback: LocalPlayback.device!,
      output: rig.local,
      isLocal: () => rig.local.value,
      onDisplay: (_) {},
      onFailure: () => fail('Duo startup failed'),
      outputInfo: () => OutputInfo.of(rig.shell),
      signalPath: () {
        if (rig.failReads) throw StateError('boom');
        final track = rig.player.track;
        return track == null
            ? null
            : buildSignalPath(
                signalInputsOf(rig.shell, null, track),
                rig.shell.l10n,
              );
      },
      l10n: () => rig.shell.l10n,
      // The diagnostics the shell hands over: straight from native.
      usbDiagnostics: () => const AndroidAudioSettings().usbDiagnostics(),
    );
    await tester.pump();
    expect(rig.session.available, isTrue);
    await rig.session.start();
    if (deck == null) {
      expect(
        await _incoming(tester, {'type': 'ready', 'engineId': rig.id}),
        isTrue,
      );
    } else {
      await deck.connect();
      expect(
        await _incoming(tester, {'type': 'ready', 'engineId': rig.id}),
        isTrue,
      );
    }
    await tester.pump();
    return rig;
  }

  AppLocalizations get l10n => shell.l10n;

  /// What the single-screen sheet shows for the current track.
  SignalPath get single =>
      buildSignalPath(signalInputsOf(shell, null, player.track!), l10n);

  void push(Map<String, Object?> state) => sink.success(state);

  /// Delivers a deck message through the host and returns engine A's reply.
  Future<Object?> send(Map<String, Object?> message) =>
      _incoming(tester, {'engineId': id, ...message});

  /// The deck restarts as the next engine generation.
  Future<void> reconnect() async {
    id++;
    expect(await _incoming(tester, {'type': 'ready', 'engineId': id}), isTrue);
    await tester.pump();
  }

  /// How often engine A sent a message of this type to the deck.
  int sent(String type) =>
      toDeck.where((message) => message['type'] == type).length;

  Iterable<Map> get outputs => [
    for (final message in toDeck)
      if (message['type'] == 'output') message,
  ];

  DeckOutput get output => DeckOutput.fromMap(outputs.last);

  Iterable<MethodCall> get toggles =>
      calls.where((call) => call.method == 'toggle');

  Iterable<MethodCall> get exclusives =>
      calls.where((call) => call.method == 'setExclusive');
}
