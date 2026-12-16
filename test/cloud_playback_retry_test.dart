import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('cloud retry sends the failed occurrence and queue revision', (
    tester,
  ) async {
    const methods = MethodChannel('app.echo.platform/playback');
    const events = EventChannel('app.echo.platform/playback/state');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    late MockStreamHandlerEventSink sink;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(onListen: (_, events) {
        sink = events;
      }),
    );
    final controller = PlayerController(playback: LocalPlayback.device!);
    addTearDown(() {
      controller.dispose();
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pump();
    const failed = {
      'trackId': 'cloud:example:track',
      'queueIndex': 2,
      'queueRevision': 7,
      'title': 'Cloud track',
      'artist': 'Band',
      'positionMs': 12500,
      'durationMs': 50000,
      'playing': false,
      'buffering': false,
      'speed': 1.0,
      'exclusive': false,
      'hasNext': true,
      'hasPrevious': true,
      'output': 'system',
      'error': 'cloudPlaybackNetwork',
    };
    sink.success(failed);
    await tester.pump();
    expect(controller.canRetryCloud, isTrue);
    controller.retryCloudPlayback();
    await tester.pump();
    final retry = calls.singleWhere(
      (call) => call.method == 'retryCloudPlayback',
    );
    expect(retry.arguments, {
      'trackId': 'cloud:example:track',
      'index': 2,
      'revision': 7,
    });
    sink.success({...failed, 'error': null, 'playing': true});
    await tester.pump();
    expect(controller.canRetryCloud, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
