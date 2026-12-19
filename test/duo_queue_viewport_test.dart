import 'dart:async';

import 'package:echo_mobile/features/duo/duo_console.dart';
import 'package:echo_mobile/features/duo/duo_protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _engine = 5;
final _tracks = [
  for (var index = 0; index < 40; index++)
    {
      'id': 'track-$index',
      'title': 'Track $index',
      'artist': 'Artist',
      'durationMs': 120000,
    },
];

Map<String, Object?> _snapshot(int? index, {int count = 40}) => {
  'type': 'queueSnapshot',
  'revision': 7,
  'currentIndex': index,
  'items': _tracks.take(count).toList(),
};

Map<String, Object?> _anchor(
  int? index,
  int seq, {
  bool playing = false,
  bool buffering = false,
  bool hasTrack = true,
}) => {
  'type': 'playback',
  'seq': seq,
  'revision': 7,
  'currentIndex': index,
  'positionMs': 1000,
  'durationMs': 120000,
  'playing': playing,
  'buffering': buffering,
  'playIntent': playing || buffering,
  'speed': 1.0,
  'hasTrack': hasTrack,
  'canSeek': hasTrack,
  'hasNext': true,
  'hasPrevious': index != null && index > 0,
};

// Use the production entry point and channel, not a test-only controller.
class _Console {
  _Console(this.tester);
  final WidgetTester tester;
  final messages = <Map>[];
  final list = find.byKey(const ValueKey('duo-queue-list'));
  Finder row(int index) => find.byKey(ValueKey('duo-queue-row-$index'));
  ScrollPosition get position => tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      )
      .position;

  Future<void> open({Future<Object?> Function(Map)? reply}) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(duoBridge, (raw) async {
      final message = raw as Map;
      if (message['type'] == 'ready') return _engine;
      messages.add(message);
      if (reply != null) return reply(message);
      return {'ok': true, 'requestId': message['requestId']};
    });
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(duoBridge, null),
    );
    await tester.pumpWidget(const DuoConsole());
    await tester.pump();
    await send({'type': 'locale', 'tag': 'zh'});
    await tester.pump();
  }

  Future<Object?> send(Map data) async {
    final result = Completer<Object?>();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      duoBridge.name,
      duoBridge.codec.encodeMessage({'engineId': _engine, ...data}),
      (reply) => result.complete(duoBridge.codec.decodeMessage(reply)),
    );
    return result.future;
  }

  Future<void> press(String key, {int repeat = 0}) async {
    for (final phase in ['down', ...List.filled(repeat, 'repeat'), 'up']) {
      await send({'type': 'key', 'key': key, 'phase': phase});
    }
    await tester.pump();
  }

  void expectVisible(int index, {bool current = true}) {
    final item = row(index);
    expect(item.hitTestable(), findsOneWidget);
    expect(tester.widget<Semantics>(item).properties.selected, isTrue);
    expect(
      find.descendant(of: item, matching: find.byIcon(Icons.pause_rounded)),
      current ? findsOneWidget : findsNothing,
    );
    final rect = tester.getRect(item);
    final viewport = tester.getRect(list);
    expect(rect.top, greaterThanOrEqualTo(viewport.top));
    expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
  }

  void expectIcons(int index, {required bool playing}) {
    final button = find.byTooltip(playing ? '暂停' : '播放');
    expect(button, findsOneWidget);
    expect(
      find.descendant(
        of: button,
        matching: find.byIcon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row(index),
        matching: find.byIcon(
          playing ? Icons.equalizer_rounded : Icons.pause_rounded,
        ),
      ),
      findsOneWidget,
    );
  }
}

void main() {
  testWidgets(
    '13 tracks: cold start at the last row, then 13 → 12 across frames',
    (tester) async {
      final ui = _Console(tester);
      await ui.open();
      await ui.send(_snapshot(12, count: 13));
      await tester.pump();
      expect(find.text('13 首'), findsOneWidget);
      expect(find.text('正在同步播放状态'), findsOneWidget);
      final attached = ui.position;
      await ui.send(_anchor(12, 1));
      await tester.pumpAndSettle();
      expect(ui.position, same(attached));
      ui.expectVisible(12);
      expect(attached.pixels, greaterThan(0));
      expect(ui.row(0).hitTestable(), findsNothing);
      final offset = attached.pixels;
      await ui.press('L1');
      expect(ui.messages.single['action'], 'previous');
      await ui.send(_snapshot(11, count: 13));
      await tester.pump();
      expect(find.text('正在同步播放状态'), findsOneWidget);
      expect(ui.position, same(attached));
      expect(ui.position.pixels, offset);
      await ui.press('A');
      await tester.tap(ui.row(11));
      expect(ui.messages, hasLength(1));
      await ui.send(_anchor(11, 2));
      await tester.pumpAndSettle();
      ui.expectVisible(11);
      expect(tester.widget<Semantics>(ui.row(12)).properties.selected, isFalse);
      expect(ui.position.pixels, offset);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    '40 tracks: both message orders, L1/R1 around 14/16/19 and B after browsing',
    (tester) async {
      final ui = _Console(tester);
      await ui.open();
      await ui.send(_snapshot(12));
      await ui.send(_anchor(12, 1));
      await tester.pumpAndSettle();
      final attached = ui.position;
      var seq = 1;
      var current = 12;
      for (final index in [
        13,
        14,
        15,
        16,
        17,
        18,
        19,
        18,
        17,
        16,
        15,
        14,
        13,
      ]) {
        final next = index > current;
        await ui.press(next ? 'R1' : 'L1');
        expect(ui.messages.last['action'], next ? 'next' : 'previous');
        final offset = attached.pixels;
        final queue = _snapshot(index);
        final playback = _anchor(index, ++seq);
        await ui.send(seq.isEven ? queue : playback);
        await tester.pump();
        expect(find.text('正在同步播放状态'), findsOneWidget);
        expect(ui.position, same(attached));
        expect(ui.position.pixels, offset);
        await ui.send(seq.isEven ? playback : queue);
        await tester.pumpAndSettle();
        ui.expectVisible(index);
        expect(ui.position.pixels, greaterThan(0));
        expect(ui.row(0).hitTestable(), findsNothing);
        current = index;
      }
      await ui.press('down', repeat: 8);
      await tester.pumpAndSettle();
      ui.expectVisible(current + 9, current: false);
      expect(ui.row(current).hitTestable(), findsNothing);
      await ui.press('B');
      await tester.pumpAndSettle();
      ui.expectVisible(current);
      expect(ui.messages, hasLength(13));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'invalid indices hold the viewport, retry restores the same row, valid zero returns home',
    (tester) async {
      final ui = _Console(tester);
      await ui.open();
      await ui.send(_snapshot(18));
      await ui.send(_anchor(18, 1));
      await tester.pumpAndSettle();
      ui.expectVisible(18);
      var seq = 1;
      final before = ui.position.pixels;
      for (final invalid in <int?>[-1, null, 40]) {
        await ui.send(_snapshot(invalid));
        await tester.pump();
        await ui.send(_anchor(invalid, ++seq, hasTrack: false));
        await tester.pumpAndSettle();
        expect(ui.position.pixels, before);
        expect(find.text('正在同步播放状态'), findsOneWidget);
        await ui.press('A');
        expect(ui.messages, isEmpty);
      }
      await ui.send(_snapshot(18));
      await ui.send(_anchor(18, ++seq));
      await tester.pumpAndSettle();
      ui.expectVisible(18);
      await ui.send({'type': 'queueError'});
      await tester.pump();
      expect(ui.list, findsNothing);
      await tester.tap(find.textContaining('点此重试'));
      await tester.pump();
      expect(ui.messages.single['type'], 'refresh');
      await ui.send(_snapshot(18));
      await ui.send(_anchor(18, ++seq));
      await tester.pumpAndSettle();
      ui.expectVisible(18);
      await ui.send(_snapshot(0));
      await tester.pump();
      expect(ui.position.pixels, greaterThan(0));
      await ui.send(_anchor(0, ++seq));
      await tester.pumpAndSettle();
      ui.expectVisible(0);
      expect(ui.position.pixels, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final delay in [400, 600]) {
    testWidgets(
      'touch play: buffer, reverse after $delay ms, then play without a second icon flip',
      (tester) async {
        final ui = _Console(tester);
        await ui.open();
        await ui.send(_snapshot(12));
        await ui.send(_anchor(12, 1));
        await tester.pumpAndSettle();
        ui.expectIcons(12, playing: false);
        await tester.tap(find.byTooltip('播放'));
        await tester.pump();
        ui.expectIcons(12, playing: true);
        expect(await ui.send(_anchor(12, 1, playing: true)), isFalse);
        await tester.pump();
        ui.expectIcons(12, playing: true);
        await ui.send(_anchor(12, 2, buffering: true));
        await tester.pump();
        ui.expectIcons(12, playing: true);
        expect(find.text('0:01'), findsOneWidget);
        await tester.pump(Duration(milliseconds: delay));
        await ui.send(_anchor(12, 3));
        await tester.pump();
        ui.expectIcons(12, playing: true);
        await ui.send(_anchor(12, 4, playing: true));
        await tester.pump();
        ui.expectIcons(12, playing: true);
        await tester.pump(const Duration(seconds: 1));
        ui.expectIcons(12, playing: true);
        expect(ui.messages.single['action'], 'toggle');
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'X pause: both icons stay paused through old, matching and reversed states, then follow external changes',
    (tester) async {
      final ui = _Console(tester);
      await ui.open();
      await ui.send(_snapshot(12));
      await ui.send(_anchor(12, 1, playing: true));
      await tester.pump();
      await tester.pump();
      ui.expectIcons(12, playing: true);
      await ui.press('X', repeat: 2);
      ui.expectIcons(12, playing: false);
      await ui.press('X');
      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      expect(ui.messages.single['action'], 'toggle');
      for (final message in [
        _anchor(12, 2, playing: true),
        _anchor(12, 3),
        _anchor(12, 4, playing: true),
        _anchor(12, 5),
      ]) {
        await ui.send(message);
        await tester.pump(const Duration(milliseconds: 100));
        ui.expectIcons(12, playing: false);
      }
      await tester.pump(const Duration(milliseconds: 500));
      await ui.send(_anchor(12, 6, playing: true));
      await tester.pump();
      ui.expectIcons(12, playing: false);
      await ui.send(_anchor(12, 7));
      await tester.pump(const Duration(seconds: 1));
      ui.expectIcons(12, playing: false);
      await ui.send(_anchor(12, 8, playing: true));
      await tester.pump();
      ui.expectIcons(12, playing: true);
      expect(ui.messages, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'late failure from previous track cannot undo X, wrong ACK rolls both icons back',
    (tester) async {
      final ui = _Console(tester);
      final old = Completer<Object?>();
      final current = Completer<Object?>();
      await ui.open(
        reply: (message) =>
            message['requestId'] == 1 ? old.future : current.future,
      );
      await ui.send(_snapshot(12));
      await ui.send(_anchor(12, 1));
      await tester.pumpAndSettle();
      await ui.press('X');
      await ui.send(_snapshot(13));
      await ui.send(_anchor(13, 2));
      await tester.pump();
      ui.expectIcons(13, playing: false);
      await ui.press('X');
      old.complete({'requestId': 1, 'ok': false});
      await tester.pump();
      ui.expectIcons(13, playing: true);
      expect(find.text('操作未完成，请重试'), findsNothing);
      current.complete({'requestId': 1, 'ok': true});
      await tester.pump();
      ui.expectIcons(13, playing: false);
      expect(find.text('操作未完成，请重试'), findsOneWidget);
      expect(ui.messages.map((m) => m['requestId']), [1, 2]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
