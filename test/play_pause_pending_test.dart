import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 播放键点下立刻翻转，不等原生服务（含播放/暂停渐变）回报。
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
    'playing': true,
    'buffering': true,
    'positionMs': 0,
    'durationMs': 200000,
    'speed': 1.0,
    'hasNext': true,
    'hasPrevious': false,
    'exclusive': false,
    'output': 'system',
  };

  Future<(PlayerController, MockStreamHandlerEventSink Function())> start(
    WidgetTester tester, {
    bool fail = false,
  }) async {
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
      if (call.method == 'toggle' && fail) {
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    final player = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      player.dispose();
      messenger.setMockStreamHandler(events, null);
      messenger.setMockMethodCallHandler(methods, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pump();
    return (player, () => sink);
  }

  testWidgets('pause shows at once and holds until the service confirms', (
    tester,
  ) async {
    final (player, sink) = await start(tester);
    expect(player.playing, isTrue);
    player.toggle();
    expect(player.playing, isFalse);
    expect(player.buffering, isFalse);
    // 渐变期间服务仍回报「在播」，按键不能跳回去。
    sink().success(base);
    await tester.pump(const Duration(milliseconds: 300));
    expect(player.playing, isFalse);
    sink().success({...base, 'playing': false, 'buffering': false});
    await tester.pump();
    expect(player.playing, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(player.playing, isFalse);
  });

  testWidgets('an unconfirmed toggle falls back to the reported state', (
    tester,
  ) async {
    final (player, _) = await start(tester);
    player.toggle();
    expect(player.playing, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(player.playing, isTrue);
  });

  testWidgets('a failed toggle reverts at once', (tester) async {
    final (player, _) = await start(tester, fail: true);
    player.toggle();
    expect(player.playing, isFalse);
    await tester.pump();
    expect(player.playing, isTrue);
  });
}
