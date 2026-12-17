import 'dart:async';

import 'package:echo_mobile/features/duo/deck_key.dart';
import 'package:echo_mobile/features/duo/input_probe_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'both paths share the same gamepad bindings, not keyboard shortcuts',
    () {
      expect(
        DeckKey.byCode.keys,
        unorderedEquals([
          'up',
          'down',
          'left',
          'right',
          'A',
          'B',
          'X',
          'Y',
          'L1',
          'R1',
        ]),
      );
      for (final key in DeckKey.values) {
        expect(DeckKey.byLogical[key.logical], key);
        expect(DeckKey.byCode[key.code], key);
      }
      expect(DeckKey.byLogical[LogicalKeyboardKey.select], DeckKey.a);
      expect(DeckKey.byLogical[LogicalKeyboardKey.keyA], isNull);
      expect(DeckKey.byLogical[LogicalKeyboardKey.audioVolumeUp], isNull);
      expect(DeckKey.byLogical[LogicalKeyboardKey.escape], isNull);
    },
  );

  test(
    'only directions repeat, Y is visible but does not trigger an action',
    () {
      for (final key in DeckKey.values) {
        final tally = InputTally();
        expect(tally.accept(key, 'repeat'), 'orphan');
        expect(tally.accept(key, 'up'), 'orphan');
        expect(
          tally.accept(key, 'down'),
          key == DeckKey.y ? 'unbound' : key.code,
        );
        expect(tally.accept(key, 'down'), 'duplicate');
        final direction = ['up', 'down', 'left', 'right'].contains(key.code);
        expect(tally.accept(key, 'repeat'), direction ? key.code : 'ignored');
        expect(tally.accept(key, 'up'), 'up');
        expect(tally.held, isEmpty);
        expect(tally.presses[key], 1);
        expect(tally.repeats, direction ? 1 : 0);
        expect(
          tally.actions,
          direction
              ? 2
              : key == DeckKey.y
              ? 0
              : 1,
        );
      }
    },
  );

  test('overlapping keys and fast complete presses remain distinct', () {
    final tally = InputTally();
    tally.accept(DeckKey.r1, 'down');
    for (var i = 0; i < 3; i++) {
      tally.accept(DeckKey.x, 'down');
      tally.accept(DeckKey.x, 'up');
    }
    expect(tally.held, {DeckKey.r1});
    expect(tally.presses[DeckKey.x], 3);
    expect(tally.actions, 4);
    expect(tally.accept(DeckKey.b, 'bad'), 'invalid');
    expect(tally.last, DeckKey.x);
  });

  testWidgets('640x480: ready, channel receipt, exclusive View path, exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = BasicMessageChannel<Object?>(
      'app.echo/duo_input',
      StandardMessageCodec(),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <Map<Object?, Object?>>[];
    var viaView = false;
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      final request = message! as Map<Object?, Object?>;
      sent.add(request);
      if (request['type'] == 'switch') viaView = !viaView;
      return {
        'ready': true,
        'round': '1234567890123',
        'path': viaView ? 'view' : 'channel',
      };
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
    );

    Future<Object?> hostKey(String name, String phase) async {
      final result = Completer<Object?>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMessage({
          'type': 'key',
          'key': name,
          'phase': phase,
          'ms': 123,
        }),
        (reply) => result.complete(channel.codec.decodeMessage(reply)),
      );
      await tester.pump();
      return result.future;
    }

    await tester.pumpWidget(const InputProbePage());
    await tester.pumpAndSettle();
    expect(sent.single['type'], 'ready');
    expect(find.text('#890123'), findsOneWidget);
    expect(find.text('已测 0/10'), findsOneWidget);
    expect(await hostKey('unknown', 'down'), isNull);
    expect(await hostKey('X', 'down'), containsPair('effect', 'X'));
    expect(await hostKey('X', 'up'), containsPair('count', 1));
    expect(find.text('播放 / 暂停'), findsOneWidget);
    expect(find.text('已测 1/10'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(sent, hasLength(1));
    expect(find.text('已测 1/10'), findsOneWidget);

    await tester.tap(find.text('切换路径'));
    await tester.pumpAndSettle();
    expect(find.textContaining('FlutterView'), findsOneWidget);
    expect(find.text('已测 0/10'), findsOneWidget);
    expect(await hostKey('X', 'down'), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final seen = sent.where((item) => item['type'] == 'seen');
    expect(seen.map((item) => item['phase']), ['down', 'up']);
    expect(seen.first['effect'], 'down');
    expect(find.text('下移一行'), findsOneWidget);
    await tester.tap(find.text('切换路径'));
    await tester.pumpAndSettle();
    expect(find.text('播放 / 暂停'), findsOneWidget);
    await tester.tap(find.text('退出测试'));
    await tester.pumpAndSettle();
    expect(sent.last['type'], 'exit');
    expect(tester.takeException(), isNull);
  });
}
