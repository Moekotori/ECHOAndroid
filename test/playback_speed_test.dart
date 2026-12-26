import 'dart:ui' show SemanticsAction;

import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/balance/channel_slider.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/player/playback_speed_control.dart';
import 'package:echo_mobile/features/player/seek_line.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const methods = MethodChannel('app.echo.platform/playback');
  const events = EventChannel('app.echo.platform/playback/state');

  testWidgets('2x progress repaints without rebuilding subsecond labels', (
    tester,
  ) async {
    final player = _TimedPlayer(tester);
    addTearDown(player.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SeekLine(player: player, color: const Color(0xffaaaaaa)),
      ),
    );
    final label = tester.widget<Text>(find.text('0:00'));
    final painter = tester
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(SeekLine),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter!;
    var paintsRequested = 0;
    painter.addListener(() => paintsRequested++);
    for (var frame = 0; frame < 50; frame++) {
      await tester.pump(const Duration(milliseconds: 8));
      expect(tester.widget<Text>(find.text('0:00')), same(label));
    }
    expect(paintsRequested, 50);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('0:01'), findsOneWidget);
    expect(find.text('-0:08'), findsOneWidget);
  });

  testWidgets('长曲进度条按需刷新，倍速下仍与播放锚点对齐', (tester) async {
    final player = _TimedPlayer(tester, duration: const Duration(minutes: 5));
    addTearDown(player.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SeekLine(player: player, color: const Color(0xffaaaaaa)),
      ),
    );
    final painter = tester
        .widget<CustomPaint>(find.byType(CustomPaint))
        .painter!;
    var paints = 0;
    painter.addListener(() => paints++);
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(microseconds: 8334));
    }
    expect(paints, inInclusiveRange(9, 11));
    expect(find.text('0:02'), findsOneWidget);
    expect(find.text('-4:57'), findsOneWidget);
  });

  testWidgets('speed and pitch mode round-trip through the Android session', (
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
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScope(
          player: player,
          child: const Scaffold(body: PlaybackSpeedControl()),
        ),
      ),
    );
    // 先打开播放速度开关，滑块才会出现。
    await tester.tap(find.byType(EchoSwitch));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final slider = tester.getRect(find.byType(ChannelSlider));
    final interrupted = await tester.startGesture(slider.center);
    await interrupted.moveBy(const Offset(60, 0));
    await interrupted.moveBy(const Offset(80, 0));
    await tester.pump();
    expect(
      tester.widget<ChannelSlider>(find.byType(ChannelSlider)).value,
      greaterThan(1),
    );
    await interrupted.cancel();
    await tester.pump();
    expect(calls, isEmpty);
    expect(tester.widget<ChannelSlider>(find.byType(ChannelSlider)).value, 1);

    final first = await tester.startGesture(slider.center);
    await first.moveBy(const Offset(65, 0));
    await first.moveBy(const Offset(75, 0));
    await tester.pump();
    final second = await tester.startGesture(slider.center);
    await second.up();
    await tester.pump();
    await first.moveBy(const Offset(40, 0));
    await first.up();
    await tester.pump();
    expect(calls, isEmpty);
    expect(tester.widget<ChannelSlider>(find.byType(ChannelSlider)).value, 1);

    final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
    final node = tester.getSemantics(find.byType(ChannelSlider));
    owner.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    expect(calls.single.arguments, {'speed': 1.05, 'nightcore': false});
    calls.clear();
    owner.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();
    // 两次动作间模拟服务没有回执，均基于实际的 1.00× 调节。
    expect(calls.single.arguments, {'speed': .95, 'nightcore': false});
    calls.clear();

    final gesture = await tester.startGesture(slider.center);
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(12, 0));
      await tester.pump();
    }
    expect(calls, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(calls.single.method, 'setPlaybackSpeed');
    expect((calls.single.arguments as Map)['speed'], greaterThan(1));
    calls.clear();
    void publish(double speed, bool nightcore, {bool locked = false}) {
      sink.success({
        'speed': speed,
        'nightcore': nightcore,
        'speedLocked': locked,
        'playing': false,
        'buffering': false,
        'hasNext': false,
        'hasPrevious': false,
        'positionMs': 0,
        'durationMs': 0,
        'exclusive': locked,
        'output': locked ? 'usbReady' : 'system',
      });
    }

    for (final (rate, nc) in [(1.0, true), (1.5, true), (1.5, false)]) {
      player.setPlaybackSpeed(rate, nightcore: nc);
      await tester.pump();
      expect(calls.last.method, 'setPlaybackSpeed');
      expect(calls.last.arguments, {'speed': rate, 'nightcore': nc});
      publish(rate, nc);
      await tester.pump();
      expect(player.speed, rate);
      expect(player.nightcore, nc);
    }
    publish(1, false, locked: true);
    await tester.pump();
    player.setPlaybackSpeed(2, nightcore: true);
    await tester.pump();
    expect(calls, hasLength(3));
    expect(player.speed, 1);
  });
}

class _TimedPlayer extends PlayerController {
  _TimedPlayer(this.tester, {this.duration = const Duration(seconds: 10)})
    : start = tester.binding.clock.now();

  final WidgetTester tester;
  final DateTime start;

  @override
  bool get playing => true;

  @override
  final Duration duration;

  @override
  double get speed => 2;

  @override
  Duration get position =>
      const Duration(milliseconds: 50) +
      tester.binding.clock.now().difference(start) * 2;
}
