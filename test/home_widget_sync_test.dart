import 'package:echo_mobile/app/home_widget_sync.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('歌词组件首次放置时加载当前曲目，移除后停止加载', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const events = EventChannel('app.echo.platform/playback/state');
    const widgets = MethodChannel('app.echo.platform/widgets');
    late MockStreamHandlerEventSink playback;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          playback = sink;
        },
      ),
    );
    messenger.setMockMethodCallHandler(widgets, (_) async => null);
    final reads = <String>[];
    final player = PlayerController(playback: LocalPlayback.device!);
    final remote = RemoteController();
    final sync = HomeWidgetSync(
      player: player,
      remote: remote,
      lyrics: (track) async {
        reads.add(track.id);
        return [];
      },
      remoteLyrics: (_) async => [],
    )..start();
    addTearDown(() {
      sync.dispose();
      remote.dispose();
      player.dispose();
      messenger.setMockMethodCallHandler(widgets, null);
      messenger.setMockStreamHandler(events, null);
    });
    await tester.pump();
    Future<void> place(bool value) async {
      await messenger.handlePlatformMessage(
        widgets.name,
        widgets.codec.encodeMethodCall(MethodCall('lyricsPlaced', value)),
        (_) {},
      );
      await tester.pump();
    }

    Future<void> play(String id) async {
      playback.success({
        'trackId': id,
        'positionMs': 0,
        'durationMs': 1000,
        'playing': true,
        'speed': 1.0,
        'hasNext': false,
        'hasPrevious': false,
        'buffering': false,
        'exclusive': false,
        'output': 'system',
      });
      await tester.pump();
    }

    await play('a');
    expect(reads, isEmpty);
    await place(true);
    await place(true);
    await play('b');
    expect(reads, ['a', 'b']);
    await place(false);
    await play('c');
    expect(reads, ['a', 'b']);
  });
}
