import 'package:echo_mobile/app/echo_app.dart';
import 'package:echo_mobile/app/tablet_player_bar.dart';
import 'package:echo_mobile/design/echo_switch.dart';
import 'package:echo_mobile/features/lyrics/catbot/catbot_instruments.dart';
import 'package:echo_mobile/features/lyrics/chat/chat_composer.dart';
import 'package:echo_mobile/features/lyrics/lyrics_appearance.dart';
import 'package:echo_mobile/features/lyrics/terminal/terminal_chrome.dart';
import 'package:echo_mobile/features/player/metro_route_view.dart';
import 'package:echo_mobile/features/player/mini_player.dart';
import 'package:echo_mobile/features/player/phosphor_controls.dart';
import 'package:echo_mobile/features/player/play_pause_ring.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

List<Object?> _feedback(WidgetTester tester) {
  final calls = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Future<void> _step(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 750));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('按键振动关闭后播放按钮和设置开关仍响应，重新开启后即时恢复触感', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController(initial: {'haptics': false});
    final calls = _feedback(tester);
    var changes = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SettingsScope(
          settings: settings,
          child: Center(
            child: EchoSwitch(
              value: false,
              onChanged: (_) => changes++,
              activeColor: const Color(0xff7788ff),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(EchoSwitch));
    expect(changes, 1);
    expect(calls, isEmpty);
    settings.set('haptics', true);
    await tester.tap(find.byType(EchoSwitch));
    expect(calls, ['HapticFeedbackType.selectionClick']);
    final drag = await tester.startGesture(
      tester.getCenter(find.byType(EchoSwitch)),
    );
    await drag.moveBy(const Offset(30, 0));
    await drag.moveBy(const Offset(20, 0));
    await drag.cancel();
    await _step(tester);
    expect(changes, 2);
    expect(calls, hasLength(1));
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await _step(tester);
    final ring = find.byType(PlayPauseRing);
    final player = PlayerScope.read(tester.element(ring));
    final wasPlaying = player.playing;
    settings.set('haptics', false);
    calls.clear();
    await tester.tap(ring);
    await _step(tester);
    expect(player.playing, !wasPlaying);
    expect(calls, isEmpty);
    settings.set('haptics', true);
    await tester.tap(ring);
    await _step(tester);
    expect(player.playing, wasPlaying);
    expect(calls, ['HapticFeedbackType.lightImpact']);
  });

  testWidgets('地铁线路站牌滑动默认静默，取消、短滑、不能切歌时无反馈', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController(
      initial: {LyricsAppearance.styleKey: '地铁线路', 'language': 'zh'},
    );
    final calls = _feedback(tester);
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await _step(tester);
    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    await tester.tap(mini);
    await _step(tester);
    Future<void> swipe(double dx, {bool cancel = false}) async {
      final station = tester.getCenter(find.text('本站'));
      final gesture = await tester.startGesture(Offset(180, station.dy));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(dx / 10, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
      await _step(tester);
    }

    final before = player.track!;
    calls.clear();
    await swipe(-145);
    expect(player.track!.id, isNot(before.id));
    expect(calls, isEmpty);
    settings.set('swipeTrackHaptics', true);
    final second = player.track!.id;
    await swipe(35);
    expect(player.track!.id, second, reason: '短滑');
    expect(calls, isEmpty);
    await swipe(145, cancel: true);
    expect(player.track!.id, second, reason: '系统取消');
    expect(calls, isEmpty);
    await swipe(145);
    expect(player.track!.id, before.id);
    expect(calls, ['HapticFeedbackType.mediumImpact']);
    settings.set('haptics', false);
    await swipe(-145);
    expect(player.track!.id, second);
    expect(calls, hasLength(1));
    player.play(before, queue: [before]);
    await _step(tester);
    settings.set('haptics', true);
    await swipe(-145);
    expect(player.track!.id, before.id);
    expect(calls, hasLength(1));
  });

  for (final tablet in [false, true]) {
    testWidgets('${tablet ? "平板" : "地铁线路"}进度条按下时记住队列位置，被打断不重启', (tester) async {
      await tester.binding.setSurfaceSize(
        tablet ? const Size(1280, 800) : const Size(360, 800),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = SettingsController(
        initial: {LyricsAppearance.styleKey: '地铁线路', 'language': 'zh'},
      );
      final feedback = _feedback(tester);
      await tester.pumpWidget(EchoApp(preview: true, settings: settings));
      await _step(tester);
      final mini = find.byType(tablet ? TabletPlayerBar : MiniPlayer);
      final player = PlayerScope.read(tester.element(mini));
      final song = player.track!;
      player.play(song, queue: [song, song]);
      if (player.playing) player.toggle();
      if (!tablet) await tester.tap(mini);
      await _step(tester);
      final bar = find.descendant(
        of: find.byType(tablet ? TabletPlayerBar : MetroRouteView),
        matching: find.byWidgetPredicate(
          (w) =>
              w is GestureDetector &&
              w.excludeFromSemantics &&
              w.onHorizontalDragUpdate != null,
        ),
      );
      final rect = tester.getRect(bar);
      feedback.clear();
      for (final action in ['second', 'next', 'valid']) {
        final first = await tester.startGesture(rect.center);
        if (action == 'second') {
          final other = await tester.startGesture(const Offset(5, 5));
          await other.up();
        } else if (action == 'next') {
          player.next();
          if (player.playing) player.toggle();
          expect(player.sampleQueueIndex, 1);
        }
        player.seek(const Duration(seconds: 2));
        await tester.pump();
        await first.moveBy(const Offset(25, 0));
        await first.moveBy(const Offset(28, 0));
        await first.up();
        await tester.pump();
        if (action == 'valid') {
          expect(player.position.inSeconds, greaterThan(2));
        } else {
          expect(player.position, const Duration(seconds: 2));
          expect(feedback, isEmpty);
        }
      }
    });
  }

  for (final (style, controls) in [
    ('消息', ChatComposer),
    ('终端', PhosphorControls),
    ('Terminal Code', TerminalPlayhead),
    ('CatBot:3', CatbotWaveform),
  ]) {
    testWidgets('$style进度条仅在有效松手时跳转，系统取消、第二指和切歌均作废', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = SettingsController(
        initial: {
          LyricsAppearance.styleKey: style,
          'language': 'zh',
          'haptics': false,
        },
      );
      final calls = _feedback(tester);
      await tester.pumpWidget(EchoApp(preview: true, settings: settings));
      await _step(tester);
      final mini = find.byType(MiniPlayer);
      final player = PlayerScope.read(tester.element(mini));
      if (player.playing) player.toggle();
      player.seek(const Duration(seconds: 5));
      await tester.tap(mini);
      await _step(tester);
      final bar = find.descendant(
        of: find.byType(controls),
        matching: find.byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragUpdate != null,
        ),
      );
      Future<TestGesture> drag() async {
        final rect = tester.getRect(bar);
        final gesture = await tester.startGesture(
          rect.centerLeft + Offset(rect.width * .1, 0),
        );
        await gesture.moveBy(Offset(rect.width * .35, 0));
        await tester.pump();
        await gesture.moveBy(Offset(rect.width * .3, 0));
        await tester.pump();
        return gesture;
      }

      final original = player.position;
      await (await drag()).cancel();
      await _step(tester);
      expect(player.position, original);
      final first = await drag();
      final second = await tester.startGesture(tester.getCenter(bar));
      await second.up();
      await first.moveBy(const Offset(12, 0));
      await first.up();
      await _step(tester);
      expect(player.position, original);
      await (await drag()).up();
      await _step(tester);
      expect(player.progress, closeTo(.75, .02));
      await tester.tap(bar);
      await _step(tester);
      expect(player.progress, closeTo(.5, .02));
      final interrupted = await drag();
      final old = player.track!.id;
      player.next();
      if (player.playing) player.toggle();
      player.seek(const Duration(seconds: 2));
      await _step(tester);
      expect(player.track!.id, isNot(old));
      await interrupted.up();
      await _step(tester);
      expect(player.position, const Duration(seconds: 2));
      final same = player.track!;
      player.play(same, queue: [same, same]);
      if (player.playing) player.toggle();
      await _step(tester);
      final stale = await drag();
      player.next();
      if (player.playing) player.toggle();
      player.seek(const Duration(seconds: 1));
      await _step(tester);
      expect(player.sampleQueueIndex, 1);
      expect(player.track!.id, same.id);
      await stale.moveBy(const Offset(10, 0));
      await stale.up();
      await _step(tester);
      expect(player.position, const Duration(seconds: 1));
      expect(calls, isEmpty);
    });
  }

  testWidgets('迷你栏滑动中切歌或按下第二指，不会连跳下一首', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = SettingsController(initial: {'swipeTrackHaptics': true});
    final calls = _feedback(tester);
    await tester.pumpWidget(EchoApp(preview: true, settings: settings));
    await _step(tester);
    final mini = find.byType(MiniPlayer);
    final player = PlayerScope.read(tester.element(mini));
    Future<TestGesture> drag() async {
      final gesture = await tester.startGesture(tester.getCenter(mini));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-70, 0));
      await tester.pump();
      return gesture;
    }

    final first = await drag();
    final old = player.track!.id;
    player.next();
    final next = player.track!.id;
    expect(next, isNot(old));
    await _step(tester);
    await first.up();
    await _step(tester);
    expect(player.track!.id, next);
    final second = await drag();
    final extra = await tester.startGesture(tester.getCenter(mini));
    await extra.up();
    await second.up();
    await _step(tester);
    expect(player.track!.id, next);
    expect(calls, isEmpty);
  });
}
