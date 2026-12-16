import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android 服务逐项写入播放方式，中途发出的状态不能让图标闪成别的方式。
void main() {
  const methods = MethodChannel('app.echo.platform/playback');
  const events = EventChannel('app.echo.platform/playback/state');
  const base = {
    'trackId': 'seed',
    'queueRevision': 1,
    'queueIndex': 0,
    'repeat': 'all',
    'shuffle': false,
    'smartRadio': false,
    'smartRadioSupported': true,
    'title': 'Seed',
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

  Future<(PlayerController, List<PlayMode>)> start(
    WidgetTester tester,
    Future<void> Function(MockStreamHandlerEventSink sink, Map args) onMode,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    late MockStreamHandlerEventSink sink;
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
      if (call.method == 'setPlayMode') {
        await onMode(sink, call.arguments as Map);
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    final seen = <PlayMode>[];
    player.addListener(() {
      if (seen.isEmpty || seen.last != player.playMode) {
        seen.add(player.playMode);
      }
    });
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pump();
    seen.clear();
    return (player, seen);
  }

  testWidgets('switching to smart radio skips intermediate native states', (
    tester,
  ) async {
    final (player, seen) = await start(tester, (sink, args) async {
      // 先写 repeat=off：此刻智能电台还没开，读回是「顺序播放」。
      sink.success({...base, 'repeat': 'off'});
      sink.success({...base, 'repeat': 'off', 'smartRadio': true});
    });
    expect(player.playMode, PlayMode.loopAll);
    player.playMode = PlayMode.smartRadio;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(seen, [PlayMode.smartRadio]);
    expect(player.playMode, PlayMode.smartRadio);
  });

  testWidgets('a mode the service never confirms falls back', (tester) async {
    final (player, seen) = await start(tester, (sink, args) async {
      // 广播等情况服务直接忽略命令。
      sink.success(base);
    });
    player.playMode = PlayMode.smartRadio;
    await tester.pump();
    expect(player.playMode, PlayMode.smartRadio);
    await tester.pump(const Duration(seconds: 2));
    expect(player.playMode, PlayMode.loopAll);
    expect(seen, [PlayMode.smartRadio, PlayMode.loopAll]);
  });
}
