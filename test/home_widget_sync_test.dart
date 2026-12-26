import 'package:echo_mobile/app/home_widget_sync.dart';
import 'package:echo_mobile/features/connect/remote_controller.dart';
import 'package:echo_mobile/features/player/player_controller.dart';
import 'package:echo_mobile/features/settings/settings_controller.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_remote.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('遥控桌面组件跟随语言显示未知艺人，不改 PC 原始标签和曲目标识', (tester) async {
    const widgets = MethodChannel('app.echo.platform/widgets');
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <Map>[];
    messenger.setMockMethodCallHandler(widgets, (call) async {
      if (call.method == 'setRemote' && call.arguments is Map) {
        sent.add(call.arguments as Map);
      }
      return null;
    });
    final player = PlayerController();
    final remote = RemoteController();
    final settings = SettingsController(initial: {'language': 'zh'});
    final sync = HomeWidgetSync(
      player: player,
      remote: remote,
      settings: settings,
      lyrics: (_) async => [],
      remoteLyrics: (_) async => [],
    )..start();
    addTearDown(() {
      sync.dispose();
      remote.dispose();
      player.dispose();
      settings.dispose();
      messenger.setMockMethodCallHandler(widgets, null);
    });
    remote.open(SampleRemote(), sample: true);
    await tester.pump();
    remote.playOnPc(const [
      PcQueueEntry(
        id: 'one',
        title: 'A',
        artist: 'Unknown Artist',
        durationMs: 60000,
      ),
      PcQueueEntry(
        id: 'two',
        title: 'B',
        artist: 'Unknown Artist Duo',
        durationMs: 60000,
      ),
    ], 0);
    await tester.pump();
    expect(sent.last['artist'], '未知艺人');
    expect(remote.connectedPlayback!.artist, 'Unknown Artist');
    settings.set('language', 'en');
    await tester.pump();
    expect(sent.last['artist'], 'Unknown artist');
    expect(sent.last['trackId'], 'pc:one');
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'TW')];
    await tester.pump();
    expect(sent.last['artist'], 'Unknown artist');
    settings.set('language', systemLanguage);
    await tester.pump();
    expect(sent.last['artist'], '未知藝人');
    tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
    await tester.pump();
    expect(sent.last['artist'], '未知艺人');
    expect(sent.last['trackId'], 'pc:one');
    expect(remote.skip(1), isTrue);
    await tester.pump();
    settings.set('language', 'zh');
    await tester.pump();
    expect(sent.last['artist'], 'Unknown Artist Duo');
  });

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
    final settings = SettingsController();
    final sync = HomeWidgetSync(
      player: player,
      settings: settings,
      remote: remote,
      lyrics: (track) async {
        reads.add(track.id);
        return [];
      },
      remoteLyrics: (_) async => [],
    )..start();
    addTearDown(() {
      sync.dispose();
      settings.dispose();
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
    settings.set('onlineLyrics', !settings.flag('onlineLyrics'));
    settings.set('lyricsPriority', '网络歌词');
    settings.set('miniTranslation', true);
    player.refreshLyrics('b');
    await tester.pump();
    expect(reads, ['a', 'b', 'b', 'b', 'b']);
    await place(false);
    settings.set('lyricsPriority', '内嵌歌词');
    player.refreshLyrics('b');
    await play('c');
    expect(reads, hasLength(5));
  });
}
